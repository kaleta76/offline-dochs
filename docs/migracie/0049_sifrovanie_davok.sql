-- 0049: šifrovanie dávok s HR Accessom (kontrakt 1.11.0). Rozhodnutie majiteľky z 30. 12. 2026.
--
-- Prečo: dávky majú chodiť aj cestou, ktorú vidí niekto iný (OneDrive). Nesú osobné čísla, časy a dni PN.
-- Ako: databáza drží len VEREJNÉ kľúče ľudí z HR a to, či je šifrovanie zapnuté. Súkromný kľúč aplikácie je tajomstvo servera, v databáze nikdy nie je.
--   Obal zostavuje a otvára aplikácia (contract/README.md).
--
-- Čo sa mení:
--   * nová tabuľka hr_peer_keys (verejné kľúče HR), RLS zapnuté, žiadne priame práva,
--   * hr_streams.encrypted (predvolene vypnuté),
--   * nové funkcie pre správcu: hr_key_add, hr_key_revoke, hr_encryption_set; interná hr_key_fingerprint,
--   * hr_transfer_overview vracia navyše organizáciu, stav šifrovania a kľúče,
--   * org_transfer.spec() a import_refs() poznajú novú tabuľku.
--
-- Vplyv: kým správca šifrovanie nezapne, nič sa nemení. Riziká: kto má účet správcu, môže pridať cudzí kľúč; každá zmena je v audite.
-- Predpoklady: 0047 (aj 0048, ak sa spúšťa v poradí). Opakovateľná. PRED SPUSTENÍM: záloha, neprebieha export organizácie.
-- Poradie: migrácia, potom aplikácia. Návrat: 0049_spat_zachranny.sql (pred návratom 0048). Nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regclass('public.hr_batches') IS NULL OR to_regclass('public.overtime_orders') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0049 potrebuje migráciu 0048. Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0049 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Migrácia 0049: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

-- ===================================================================================================== 1. tabuľka
ALTER TABLE public.hr_streams ADD COLUMN IF NOT EXISTS encrypted boolean NOT NULL DEFAULT false;
CREATE TABLE IF NOT EXISTS public.hr_peer_keys (
  organization_id uuid NOT NULL,
  stream text NOT NULL,
  sign_id text NOT NULL CHECK (sign_id ~ '^[0-9a-f]{64}$'),   -- SHA-256 podpisového kľúča (SPKI)
  enc_id text NOT NULL CHECK (enc_id ~ '^[0-9a-f]{64}$'),
  sign_key text NOT NULL,                                     -- verejný kľúč, SPKI v base64
  enc_key text NOT NULL,
  added_at timestamptz NOT NULL DEFAULT now(),
  added_by uuid,
  revoked_at timestamptz,
  revoked_by uuid,
  PRIMARY KEY (organization_id, stream, sign_id),
  UNIQUE (organization_id, stream, enc_id),
  FOREIGN KEY (organization_id, stream) REFERENCES public.hr_streams (organization_id, stream) ON DELETE CASCADE
);
COMMENT ON TABLE public.hr_peer_keys IS 'Migrácia 0049: verejné kľúče ľudí z HR pre šifrované dávky. Súkromné kľúče v databáze nie sú.';
ALTER TABLE public.hr_peer_keys ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hr_peer_keys FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.hr_peer_keys TO service_role;

-- ===================================================================================================== 2. funkcie
-- Odtlačok na porovnanie človekom, rovnaký ako contract/tools/envelope.mjs a HR Access.
CREATE OR REPLACE FUNCTION public.hr_key_fingerprint(_org uuid, _side text, _stream text, _sign text, _enc text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT string_agg(substr('0123456789ABCDEFGHJKMNPQRSTVWXYZ', get_byte(d.h, i) % 32 + 1, 1) || CASE WHEN i IN (3, 7, 11) THEN '-' ELSE '' END, '' ORDER BY i)
    FROM (SELECT sha256(convert_to('DOCHS-KLUC|1|' || _org || '|' || _side || '|' || _stream || '|' || _sign || '|' || _enc, 'UTF8')) AS h) d, generate_series(0, 15) i
$$;

-- Pridá kľúč človeka z HR (alebo znova povolí zrušený). Podpis súboru s kľúčom overila aplikácia, odtlačok porovnal správca.
CREATE OR REPLACE FUNCTION public.hr_key_add(_stream text, _sign_key text, _enc_key text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); s public.hr_streams; k text; raw bytea; ids text[] := '{}'; f text;
BEGIN
  s := public.hr_stream_lock(org, _stream);
  FOREACH k IN ARRAY ARRAY[_sign_key, _enc_key] LOOP
    -- RSA 3072, exponent 65537: pevný začiatok aj koniec a jediný možný zápis v base64
    IF COALESCE(length(k), 0) <> 564 OR k !~ '^[A-Za-z0-9+/]+=$' THEN RAISE EXCEPTION 'Neplatný verejný kľúč'; END IF;
    raw := decode(k, 'base64');
    IF length(raw) <> 422 OR encode(substr(raw, 1, 33), 'hex') <> '308201a2300d06092a864886f70d01010105000382018f003082018a0282018100' OR get_byte(raw, 33) < 128
       OR encode(substr(raw, 418), 'hex') <> '0203010001' OR translate(encode(raw, 'base64'), E'\n', '') <> k THEN RAISE EXCEPTION 'Neplatný verejný kľúč'; END IF;
    ids := ids || encode(sha256(raw), 'hex');
  END LOOP;
  IF ids[1] = ids[2] THEN RAISE EXCEPTION 'Kľúč na podpis a na šifrovanie musia byť rôzne'; END IF;
  IF (SELECT count(*) FROM public.hr_peer_keys x WHERE x.organization_id = org AND x.stream = _stream AND x.revoked_at IS NULL AND x.sign_id <> ids[1]) >= 5 THEN
    RAISE EXCEPTION 'Najviac 5 platných kľúčov HR. Najprv zrušte ten, ktorý sa už nepoužíva.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.hr_peer_keys x WHERE x.organization_id = org AND x.stream = _stream AND (x.sign_id = ids[1]) <> (x.enc_id = ids[2])) THEN RAISE EXCEPTION 'Polovica tohto kľúča už patrí inému. Vytvorte v HR Accesse nový.'; END IF;
  INSERT INTO public.hr_peer_keys AS x (organization_id, stream, sign_id, enc_id, sign_key, enc_key, added_by) VALUES (org, _stream, ids[1], ids[2], _sign_key, _enc_key, auth.uid())
  ON CONFLICT (organization_id, stream, sign_id) DO UPDATE SET revoked_at = NULL, revoked_by = NULL, added_at = now(), added_by = auth.uid() WHERE x.revoked_at IS NOT NULL;
  f := public.hr_key_fingerprint(org, 'HR', _stream, _sign_key, _enc_key);
  IF FOUND THEN INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.key_added', org::text, jsonb_build_object('stream', _stream, 'fingerprint', f)); END IF;
  RETURN f;
END $$;

CREATE OR REPLACE FUNCTION public.hr_key_revoke(_stream text, _sign_id text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); s public.hr_streams; r public.hr_peer_keys;
BEGIN
  s := public.hr_stream_lock(org, _stream);
  SELECT * INTO r FROM public.hr_peer_keys x WHERE x.organization_id = org AND x.stream = _stream AND x.sign_id = _sign_id AND x.revoked_at IS NULL;
  IF r.sign_id IS NULL THEN RAISE EXCEPTION 'Kľúč neexistuje alebo je už zrušený'; END IF;
  IF s.encrypted AND NOT EXISTS (SELECT 1 FROM public.hr_peer_keys x WHERE x.organization_id = org AND x.stream = _stream AND x.revoked_at IS NULL AND x.sign_id <> _sign_id) THEN
    RAISE EXCEPTION 'Je to posledný platný kľúč HR. Najprv pridajte nový, alebo vypnite šifrovanie.';
  END IF;
  UPDATE public.hr_peer_keys x SET revoked_at = now(), revoked_by = auth.uid() WHERE x.organization_id = org AND x.stream = _stream AND x.sign_id = _sign_id;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.key_revoked', org::text, jsonb_build_object('stream', _stream, 'fingerprint', public.hr_key_fingerprint(org, 'HR', _stream, r.sign_key, r.enc_key)));
END $$;

CREATE OR REPLACE FUNCTION public.hr_encryption_set(_stream text, _on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); s public.hr_streams;
BEGIN
  s := public.hr_stream_lock(org, _stream);
  IF _on IS NULL THEN RAISE EXCEPTION 'Neplatná hodnota'; END IF;
  IF _on AND NOT EXISTS (SELECT 1 FROM public.hr_peer_keys x WHERE x.organization_id = org AND x.stream = _stream AND x.revoked_at IS NULL) THEN RAISE EXCEPTION 'Najprv pridajte aspoň jeden kľúč HR.'; END IF;
  IF s.encrypted = _on THEN RETURN; END IF;
  UPDATE public.hr_streams x SET encrypted = _on WHERE x.organization_id = org AND x.stream = _stream;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.encryption_set', org::text, jsonb_build_object('stream', _stream, 'on', _on));
END $$;

-- ===================================================================================================== 3. úprava doterajších funkcií (náhradou presného textu)
DO $uprava$
DECLARE def text; lbl text;
BEGIN
  def := pg_get_functiondef('public.hr_transfer_overview()'::regprocedure);
  IF position('hr_peer_keys' IN def) = 0 THEN
    def := pg_temp.zamen_raz(def, '''restored'', s.restored, ', '''restored'', s.restored, ''encrypted'', s.encrypted, ''keys'', (SELECT COALESCE(jsonb_agg(jsonb_build_object(''sign_id'', k.sign_id, ''enc_id'', k.enc_id, ''sign_key'', k.sign_key, ''enc_key'', k.enc_key, ''fingerprint'', public.hr_key_fingerprint(org, ''HR'', k.stream, k.sign_key, k.enc_key), ''added_at'', k.added_at, ''revoked_at'', k.revoked_at) ORDER BY k.added_at, k.sign_id), ''[]''::jsonb) FROM public.hr_peer_keys k WHERE k.organization_id = org AND k.stream = s.stream), ', 'public.hr_transfer_overview()');
    EXECUTE pg_temp.zamen_raz(def, 'RETURN jsonb_build_object(', 'RETURN jsonb_build_object(''organization_id'', org, ', 'public.hr_transfer_overview()');
  END IF;
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  IF position('hr_peer_keys' IN def) = 0 THEN
    lbl := ') v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord';
    EXECUTE pg_temp.zamen_raz(def, lbl, ',(42, ''public.hr_peer_keys'', NULL, ''organization_id = $1'', ''stream, sign_id'', ''rows'', ''{}'', ''{}'') ' || lbl, 'org_transfer.spec()');
  END IF;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  IF position('hr_peer_keys' IN def) = 0 THEN
    lbl := '(''public.hr_overtime_orders'', ''user_id'', ''owner'')';
    EXECUTE pg_temp.zamen_raz(def, lbl, lbl || ', (''public.hr_peer_keys'', ''organization_id'', ''org''), (''public.hr_peer_keys'', ''stream'', ''own''), (''public.hr_peer_keys'', ''added_by'', ''user_loose''), (''public.hr_peer_keys'', ''revoked_by'', ''user_loose'')', 'org_transfer.import_refs()');
  END IF;
END
$uprava$;

-- ===================================================================================================== 4. práva
REVOKE ALL ON FUNCTION public.hr_key_fingerprint(uuid, text, text, text, text), public.hr_key_add(text, text, text), public.hr_key_revoke(text, text), public.hr_encryption_set(text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.hr_key_add(text, text, text), public.hr_key_revoke(text, text), public.hr_encryption_set(text, boolean) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
