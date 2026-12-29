-- 0047: dávky s potvrdením medzi serverom a HR Accessom (kontrakt 1.10.0, protokol 1). Schválené 29. 12. 2026.
--
-- Prečo: server dnes nevie, či HR prevzalo razenia, a HR nevie, kedy súbor vznikol a či kiosk nemá razenia u seba.
-- Ako: aplikácia zostaví dávku (contract/README.md) z doterajších súborov. Databáza prideľuje poradie, určuje mesiace, drží stav a potvrdenia
--   a pri dávke z HR rozhodne, či sa použije. Obsah prijímajú doterajšie funkcie import_hr_data a settings_import_access.
--
-- Čo sa mení:
--   * nové tabuľky hr_streams (prenos s jednou inštanciou HR) a hr_batches (dávky oboch smerov); RLS zapnuté, žiadne priame práva,
--   * kiosks: waiting (počet razení, ktoré kiosk ešte neodoslal) a waiting_at (kedy to nahlásil); nová funkcia kiosk_queue_report,
--   * nové funkcie pre správcu: hr_transfer_set, hr_transfer_overview, hr_transfer_new_generation, hr_batch_prepare, hr_batch_store, hr_batch_download,
--     hr_receipt_prepare, hr_batch_accept, hr_batch_reject, hr_batch_confirm a interné hr_receipt_code, hr_batch_months, hr_batch_finish, hr_receipts_apply,
--   * org_transfer.spec() a import_refs() poznajú nové tabuľky.
--
-- Vplyv: prenos je vypnutý, kým ho správca nezapne; doterajší export a prijatie súborov fungujú ďalej. Doterajšie funkcie, razenia ani hash reťaz sa nemenia.
-- Riziká: hr_batches drží obsah odoslanej dávky (osobné čísla a časy), kým HR dávku nespracuje, aby sa dala poslať znova tá istá. Potom sa obsah zmaže.
--   Dávka nie je podpísaná: kto má účet správcu, môže nahrať vymyslenú (rovnako ako dnes samotný súbor). Všetko je v audite bez osobných čísel.
--
-- Predpoklady: 0046. Opakovateľná. PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md), neprebieha export organizácie.
-- Poradie: migrácia, potom aplikácia. Návrat: 0047_spat_zachranny.sql (pred návratom 0046). Pred prenosom organizácie treba 0047 na oboch serveroch.
-- Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regclass('public.hr_overtime_orders') IS NULL OR to_regprocedure('public.import_hr_data(jsonb,boolean)') IS NULL OR to_regprocedure('public.settings_admin_org()') IS NULL
     OR to_regprocedure('public.kiosk_by_key(text)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0047 potrebuje migráciu 0046. Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0047 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Migrácia 0047: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

-- ===================================================================================================== 1. tabuľky
CREATE TABLE IF NOT EXISTS public.hr_streams (
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  stream text NOT NULL CHECK (stream ~ '^[A-Z0-9]{1,12}$'),
  enabled boolean NOT NULL DEFAULT true,
  from_month date NOT NULL CHECK (extract(day FROM from_month) = 1),
  generation uuid NOT NULL DEFAULT gen_random_uuid(),
  old_generations text[] NOT NULL DEFAULT '{}',
  peer_generation text,
  peer_old_generations text[] NOT NULL DEFAULT '{}',
  peer_seen_at timestamptz,                    -- čas vzniku najnovšej hlavičky z HR
  resend_all boolean NOT NULL DEFAULT false,   -- HR bola obnovená zo zálohy: ďalšia dávka nesie všetky mesiace
  restored boolean NOT NULL DEFAULT false,     -- obnovený bol tento server: ďalšia dávka až po novej generácii
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (organization_id, stream)
);
CREATE TABLE IF NOT EXISTS public.hr_batches (
  organization_id uuid NOT NULL,
  stream text NOT NULL,
  direction text NOT NULL CHECK (direction IN ('SRV_HR', 'HR_SRV')),
  id uuid NOT NULL,
  generation uuid NOT NULL,
  seq int NOT NULL CHECK (seq > 0),
  created_at timestamptz NOT NULL,
  state text NOT NULL CHECK (state IN ('DRAFT', 'PREPARED', 'SENT', 'RECEIVED', 'PROCESSED', 'REJECTED', 'SUPERSEDED')),
  sha256 text CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  size int,
  content text,                                -- base64; len odchádzajúca dávka, ktorú HR ešte nespracovalo
  months jsonb NOT NULL DEFAULT '[]',          -- odchádzajúca: [{month, fp, final}]
  sources jsonb NOT NULL DEFAULT '[]',
  receipts jsonb NOT NULL DEFAULT '[]',        -- odchádzajúca: potvrdenia, ktoré niesla
  resend_all boolean NOT NULL DEFAULT false,
  result jsonb,                                -- potvrdenie: {sha256, result, at, new, known, waiting, failed, reason}
  receipt_confirmed boolean NOT NULL DEFAULT false,   -- prichádzajúca: HR už vie, ako dopadla
  sent_at timestamptz, done_at timestamptz,
  created_by uuid,
  PRIMARY KEY (organization_id, stream, direction, id),
  FOREIGN KEY (organization_id, stream) REFERENCES public.hr_streams (organization_id, stream) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS hr_batches_seq ON public.hr_batches (organization_id, stream, direction, generation, seq DESC);
COMMENT ON TABLE public.hr_streams IS 'Migrácia 0047: prenos dávok s jednou inštanciou HR Accessu.';
COMMENT ON TABLE public.hr_batches IS 'Migrácia 0047: dávky oboch smerov a ich potvrdenia. Obsah odchádzajúcej dávky sa po spracovaní v HR zmaže.';
ALTER TABLE public.hr_streams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_batches ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hr_streams, public.hr_batches FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.hr_streams, public.hr_batches TO service_role;
ALTER TABLE public.kiosks ADD COLUMN IF NOT EXISTS waiting int CHECK (waiting >= 0), ADD COLUMN IF NOT EXISTS waiting_at timestamptz;

-- ===================================================================================================== 2. kiosk hlási, koľko razení ešte neodoslal
CREATE OR REPLACE FUNCTION public.kiosk_queue_report(_key text, _waiting int) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _waiting IS NULL OR _waiting NOT BETWEEN 0 AND 1000000 THEN RAISE EXCEPTION 'Neplatný počet'; END IF;
  UPDATE public.kiosks x SET waiting = _waiting, waiting_at = now(), last_seen_at = now() WHERE x.id = k.id;
END $$;

-- ===================================================================================================== 3. pomocné funkcie (klient ich nevolá)
CREATE OR REPLACE FUNCTION public.hr_utc(_t timestamptz) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT to_char(_t AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') $$;

-- Kód na ručné potvrdenie, rovnaký ako contract/tools/verify_batch.py receipt_code.
CREATE OR REPLACE FUNCTION public.hr_receipt_code(_batch uuid, _sha text, _result text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT left(c.s, 5) || '-' || right(c.s, 5) FROM (
    SELECT string_agg(substr('0123456789ABCDEFGHJKMNPQRSTVWXYZ', get_byte(sha256(convert_to('DOCHS-POTVRDENIE|1|' || _batch || '|' || _sha || '|' || _result, 'UTF8')), i) % 32 + 1, 1), '' ORDER BY i) AS s
      FROM generate_series(0, 9) i) c
$$;

-- Zámok a riadok prenosu. Kto nie je správca alebo prenos nemá, dostane chybu.
CREATE OR REPLACE FUNCTION public.hr_stream_lock(_org uuid, _stream text) RETURNS public.hr_streams
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.hr_streams;
BEGIN
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.organization_id = _org AND t.state IN ('ready', 'exported')) THEN RAISE EXCEPTION 'Organizácia sa práve presúva na iný server. Skúste neskôr.'; END IF;
  SELECT * INTO s FROM public.hr_streams x WHERE x.organization_id = _org AND x.stream = _stream FOR UPDATE;
  IF s.stream IS NULL OR NOT s.enabled THEN RAISE EXCEPTION 'Prenos dávok s HR (%) nie je zapnutý.', COALESCE(_stream, '?'); END IF;
  RETURN s;
END $$;

-- Mesiace, ktoré má niesť ďalšia dávka: zmenené od poslednej spracovanej, tie, za ktoré HR ešte nespracovalo záverečnú dávku, alebo všetky (resend_all).
CREATE OR REPLACE FUNCTION public.hr_batch_months(_s public.hr_streams, _sources jsonb, _at timestamptz) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  WITH m AS (
    SELECT g::date AS mon, (g AT TIME ZONE 'Europe/Bratislava') AS od, ((g + interval '1 month') AT TIME ZONE 'Europe/Bratislava') AS po
      FROM generate_series(_s.from_month::timestamp, date_trunc('month', _at AT TIME ZONE 'Europe/Bratislava'), interval '1 month') g
  ), t AS (
    SELECT m.mon, m.po, md5(COALESCE((SELECT string_agg(p.id || '|' || COALESCE(p.record_hash, '') || '|' || p.device_verification || '|' || COALESCE(p.voided_at::text, '') || '|' || COALESCE(f.sap_id, ''), ',' ORDER BY p.id)
        FROM public.punches p JOIN public.profiles f ON f.id = p.user_id WHERE f.organization_id = _s.organization_id AND p.client_time >= m.od AND p.client_time < m.po), '')) AS fp FROM m
  ), u AS (
    SELECT t.*, (SELECT x.v FROM public.hr_batches b CROSS JOIN LATERAL jsonb_array_elements(b.months) x(v)
        WHERE b.organization_id = _s.organization_id AND b.stream = _s.stream AND b.direction = 'SRV_HR' AND b.state = 'PROCESSED' AND b.generation = _s.generation AND x.v ->> 'month' = to_char(t.mon, 'YYYY-MM')
        ORDER BY b.seq DESC LIMIT 1) AS last FROM t
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object('month', to_char(u.mon, 'YYYY-MM'), 'fp', u.fp,
      'final', _at >= u.po AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(_sources) z(v)
         WHERE COALESCE((z.v ->> 'last_contact')::timestamptz < u.po, true) OR COALESCE((z.v ->> 'waiting')::int, 1) > 0)) ORDER BY u.mon), '[]'::jsonb)
    FROM u WHERE _s.resend_all OR u.last IS NULL OR u.last ->> 'fp' <> u.fp OR NOT (u.last ->> 'final')::boolean
$$;

-- Konečný výsledok odchádzajúcej dávky. Obsah sa už nebude posielať, preto sa zmaže; staršie nevybavené dávky sú tým prekonané.
CREATE OR REPLACE FUNCTION public.hr_batch_finish(_b public.hr_batches, _result text, _at timestamptz, _receipt jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  UPDATE public.hr_batches x SET state = _result, done_at = _at, result = _receipt, content = NULL
   WHERE (x.organization_id, x.stream, x.direction, x.id) = (_b.organization_id, _b.stream, 'SRV_HR', _b.id);
  IF _result <> 'PROCESSED' THEN RETURN; END IF;
  UPDATE public.hr_batches x SET state = 'SUPERSEDED', done_at = _at, content = NULL
   WHERE x.organization_id = _b.organization_id AND x.stream = _b.stream AND x.direction = 'SRV_HR' AND x.generation = _b.generation AND x.seq < _b.seq AND x.state NOT IN ('PROCESSED', 'SUPERSEDED');
  -- HR dávku spracovala, takže pozná aj potvrdenia, ktoré niesla
  UPDATE public.hr_batches x SET receipt_confirmed = true
   WHERE x.organization_id = _b.organization_id AND x.stream = _b.stream AND x.direction = 'HR_SRV'
     AND EXISTS (SELECT 1 FROM jsonb_array_elements(_b.receipts) r(v) WHERE r.v ->> 'batch_id' = x.id::text AND r.v ->> 'result' = x.result ->> 'result');
  IF _b.resend_all THEN UPDATE public.hr_streams s SET resend_all = false WHERE s.organization_id = _b.organization_id AND s.stream = _b.stream; END IF;
END $$;

-- Potvrdenia a posledná spracovaná dávka z hlavičky HR. Vráti počet dávok, ktorým sa zmenil stav.
CREATE OR REPLACE FUNCTION public.hr_receipts_apply(_s public.hr_streams, _head jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r jsonb; b public.hr_batches; n int := 0; at_ timestamptz := (_head ->> 'created_at')::timestamptz; lp jsonb := _head -> 'last_processed'; top int; done int;
BEGIN
  FOR r IN SELECT x.v FROM jsonb_array_elements(COALESCE(_head -> 'receipts', '[]'::jsonb)) x(v) LOOP
    SELECT * INTO b FROM public.hr_batches x WHERE x.organization_id = _s.organization_id AND x.stream = _s.stream AND x.direction = 'SRV_HR' AND x.id::text = r ->> 'batch_id' AND x.sha256 IS NOT NULL;
    CONTINUE WHEN b.id IS NULL OR b.state IN ('PROCESSED', 'SUPERSEDED') OR (r ->> 'result' <> 'REJECTED' AND r ->> 'sha256' <> b.sha256);
    IF r ->> 'result' IN ('PROCESSED', 'SUPERSEDED') THEN PERFORM public.hr_batch_finish(b, r ->> 'result', (r ->> 'at')::timestamptz, r - 'batch_id');
    -- staršia správa neprepíše novšiu (napr. oneskorené odmietnutie poškodenej kópie)
    ELSIF COALESCE((b.result ->> 'at')::timestamptz < (r ->> 'at')::timestamptz, true) THEN
      UPDATE public.hr_batches x SET state = r ->> 'result', result = r - 'batch_id' WHERE (x.organization_id, x.stream, x.direction, x.id) = (b.organization_id, b.stream, b.direction, b.id);
    ELSE CONTINUE; END IF;
    n := n + 1;
  END LOOP;

  IF _s.peer_seen_at >= at_ THEN RETURN n; END IF;   -- stará hlavička o stave HR nič nehovorí
  UPDATE public.hr_streams s SET peer_seen_at = at_ WHERE s.organization_id = _s.organization_id AND s.stream = _s.stream;
  SELECT max(x.seq) INTO top FROM public.hr_batches x WHERE x.organization_id = _s.organization_id AND x.stream = _s.stream AND x.direction = 'SRV_HR' AND x.generation = _s.generation AND x.state <> 'DRAFT';
  -- čo HR podľa nás mala mať spracované v čase, keď hlavička vznikla
  SELECT max(x.seq) INTO done FROM public.hr_batches x WHERE x.organization_id = _s.organization_id AND x.stream = _s.stream AND x.direction = 'SRV_HR' AND x.generation = _s.generation AND x.state = 'PROCESSED' AND x.done_at < at_;
  IF jsonb_typeof(lp) = 'object' AND lp ->> 'generation' = _s.generation::text THEN
    SELECT * INTO b FROM public.hr_batches x WHERE x.organization_id = _s.organization_id AND x.stream = _s.stream AND x.direction = 'SRV_HR' AND x.id::text = lp ->> 'batch_id' AND x.state <> 'DRAFT';
    IF b.id IS NULL OR (lp ->> 'seq')::int > COALESCE(top, 0) THEN
      UPDATE public.hr_streams s SET restored = true WHERE s.organization_id = _s.organization_id AND s.stream = _s.stream;
      RETURN n;
    END IF;
    IF b.state NOT IN ('PROCESSED', 'SUPERSEDED') THEN PERFORM public.hr_batch_finish(b, 'PROCESSED', at_, NULL); n := n + 1; END IF;
    IF (lp ->> 'seq')::int < done THEN UPDATE public.hr_streams s SET resend_all = true WHERE s.organization_id = _s.organization_id AND s.stream = _s.stream; END IF;
  ELSIF jsonb_typeof(lp) = 'object' AND NOT lp ->> 'generation' = ANY (_s.old_generations) THEN
    UPDATE public.hr_streams s SET restored = true WHERE s.organization_id = _s.organization_id AND s.stream = _s.stream;
  ELSIF done IS NOT NULL THEN   -- HR nepozná nič z toho, čo už raz spracovala
    UPDATE public.hr_streams s SET resend_all = true WHERE s.organization_id = _s.organization_id AND s.stream = _s.stream;
  END IF;
  RETURN n;
END $$;

-- Tvar hlavičky dávky z HR (rozložil ju server aplikácie). Chybný tvar = výnimka, nič sa nezapíše.
CREATE OR REPLACE FUNCTION public.hr_head_check(_head jsonb, _sha text, _org uuid) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE u text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'; t text := '^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]Z$'; lp jsonb := _head -> 'last_processed'; r jsonb; ok boolean;
BEGIN
  IF _head IS NULL OR jsonb_typeof(_head) <> 'object' OR COALESCE(_sha, '') !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'Neplatná hlavička dávky'; END IF;
  IF _head ->> 'organization_id' IS DISTINCT FROM _org::text THEN RAISE EXCEPTION 'Dávka patrí inej organizácii'; END IF;
  IF _head ->> 'direction' IS DISTINCT FROM 'HR_SRV' THEN RAISE EXCEPTION 'Toto je dávka pre HR, nie z HR'; END IF;
  ok := COALESCE(_head ->> 'kind' IN ('BATCH', 'RECEIPT') AND _head ->> 'generation' ~ u AND _head ->> 'batch_id' ~ u AND _head ->> 'created_at' ~ t
    AND public.hr_int(_head -> 'seq', 0, 999999999) IS NOT NULL AND (_head ->> 'kind' = 'BATCH') = (_head ->> 'seq' <> '0') AND jsonb_typeof(_head -> 'receipts') = 'array' AND jsonb_array_length(_head -> 'receipts') <= 200, false);
  IF ok AND jsonb_typeof(lp) = 'object' THEN ok := COALESCE(lp ->> 'generation' ~ u AND lp ->> 'batch_id' ~ u AND public.hr_int(lp -> 'seq', 1, 999999999) IS NOT NULL, false);
  ELSIF ok THEN ok := COALESCE(jsonb_typeof(lp) = 'null', true); END IF;
  IF ok THEN
    FOR r IN SELECT x.v FROM jsonb_array_elements(_head -> 'receipts') x(v) LOOP
      ok := ok AND COALESCE(jsonb_typeof(r) = 'object' AND r ->> 'batch_id' ~ u AND r ->> 'sha256' ~ '^[0-9a-f]{64}$' AND r ->> 'result' IN ('RECEIVED', 'PROCESSED', 'REJECTED', 'SUPERSEDED') AND r ->> 'at' ~ t
        AND public.hr_int(r -> 'new', 0, 999999999) IS NOT NULL AND public.hr_int(r -> 'known', 0, 999999999) IS NOT NULL AND public.hr_int(r -> 'waiting', 0, 999999999) IS NOT NULL AND public.hr_int(r -> 'failed', 0, 999999999) IS NOT NULL
        AND r ->> 'reason' ~ '^(-|[A-Z_]{1,30})$', false);
    END LOOP;
  END IF;
  IF NOT ok THEN RAISE EXCEPTION 'Neplatná hlavička dávky'; END IF;
END $$;

-- ===================================================================================================== 4. zapnutie, nová generácia
CREATE OR REPLACE FUNCTION public.hr_transfer_set(_enabled boolean, _from date DEFAULT NULL, _stream text DEFAULT 'HR1') RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); f date := date_trunc('month', _from)::date; mon date := date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava')::date;
BEGIN
  IF _enabled IS NULL OR COALESCE(_stream, '') !~ '^[A-Z0-9]{1,12}$' THEN RAISE EXCEPTION 'Neplatná požiadavka'; END IF;
  IF f IS NOT NULL AND f NOT BETWEEN (mon - interval '36 months')::date AND mon THEN RAISE EXCEPTION 'Začiatok prenosu môže byť najviac 36 mesiacov dozadu a nie v budúcnosti'; END IF;
  IF _enabled THEN
    INSERT INTO public.hr_streams AS s (organization_id, stream, from_month) VALUES (org, _stream, COALESCE(f, mon))
    ON CONFLICT (organization_id, stream) DO UPDATE SET enabled = true, from_month = COALESCE(f, s.from_month);
  ELSE
    UPDATE public.hr_streams s SET enabled = false WHERE s.organization_id = org AND s.stream = _stream;
    IF NOT FOUND THEN RETURN; END IF;
  END IF;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.transfer_set', org::text, jsonb_build_object('stream', _stream, 'enabled', _enabled, 'from', to_char(f, 'YYYY-MM')));
END $$;

-- Tento server bol obnovený zo zálohy: poradie sa začne odznova pod novým označením a pošle sa všetko.
CREATE OR REPLACE FUNCTION public.hr_transfer_new_generation(_stream text DEFAULT 'HR1', _confirm boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); s public.hr_streams;
BEGIN
  IF NOT COALESCE(_confirm, false) THEN RAISE EXCEPTION 'Zmena nebola potvrdená'; END IF;
  s := public.hr_stream_lock(org, _stream);
  UPDATE public.hr_batches b SET state = 'SUPERSEDED', done_at = now(), content = NULL WHERE b.organization_id = org AND b.stream = _stream AND b.direction = 'SRV_HR' AND b.state NOT IN ('PROCESSED', 'SUPERSEDED');
  UPDATE public.hr_streams x SET old_generations = x.old_generations || x.generation::text, generation = gen_random_uuid(), restored = false, resend_all = true WHERE x.organization_id = org AND x.stream = _stream;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.transfer_new_generation', org::text, jsonb_build_object('stream', _stream));
END $$;

-- ===================================================================================================== 5. dávka pre HR
-- Potvrdenia, o ktorých HR ešte nevie.
CREATE OR REPLACE FUNCTION public.hr_pending_receipts(_org uuid, _stream text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT COALESCE(jsonb_agg(jsonb_build_object('batch_id', q.id) || q.result ORDER BY q.done_at, q.id), '[]'::jsonb) FROM (
    SELECT b.id, b.result, b.done_at FROM public.hr_batches b WHERE b.organization_id = _org AND b.stream = _stream AND b.direction = 'HR_SRV' AND NOT b.receipt_confirmed ORDER BY b.done_at DESC, b.id LIMIT 100) q
$$;
CREATE OR REPLACE FUNCTION public.hr_last_processed(_s public.hr_streams) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('generation', b.generation, 'seq', b.seq, 'batch_id', b.id) FROM public.hr_batches b
   WHERE b.organization_id = _s.organization_id AND b.stream = _s.stream AND b.direction = 'HR_SRV' AND b.generation::text = _s.peer_generation AND b.state = 'PROCESSED' ORDER BY b.seq DESC LIMIT 1
$$;

-- Pridelí poradie a určí, čo má dávka niesť. Súbory potom zostaví server aplikácie a uloží ich cez hr_batch_store. created_at je pred čítaním razení.
CREATE OR REPLACE FUNCTION public.hr_batch_prepare(_stream text DEFAULT 'HR1') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); s public.hr_streams; t timestamptz := date_trunc('second', now()); src jsonb; mes jsonb; rec jsonb; n int; bid uuid := gen_random_uuid();
BEGIN
  s := public.hr_stream_lock(org, _stream);
  IF s.restored THEN RAISE EXCEPTION 'HR pozná dávky, ktoré tento server nemá. Server bol zrejme obnovený zo zálohy. Najprv potvrďte nové číslovanie dávok.'; END IF;
  DELETE FROM public.hr_batches b WHERE b.organization_id = org AND b.stream = _stream AND b.state = 'DRAFT';
  SELECT COALESCE(jsonb_agg(jsonb_build_object('device_id', k.id, 'last_contact', public.hr_utc(COALESCE(k.waiting_at, k.last_seen_at)), 'waiting', k.waiting) ORDER BY k.id), '[]'::jsonb) INTO src
    FROM public.kiosks k WHERE k.organization_id = org AND k.status = 'active';
  mes := public.hr_batch_months(s, src, t); rec := public.hr_pending_receipts(org, _stream);
  SELECT COALESCE(max(b.seq), 0) + 1 INTO n FROM public.hr_batches b WHERE b.organization_id = org AND b.stream = _stream AND b.direction = 'SRV_HR' AND b.generation = s.generation;
  INSERT INTO public.hr_batches (organization_id, stream, direction, id, generation, seq, created_at, state, months, sources, receipts, resend_all, created_by)
  VALUES (org, _stream, 'SRV_HR', bid, s.generation, n, t, 'DRAFT', mes, src, rec, s.resend_all, auth.uid());
  RETURN jsonb_build_object('kind', 'BATCH', 'organization_id', org, 'stream', _stream, 'direction', 'SRV_HR', 'generation', s.generation, 'seq', n, 'batch_id', bid, 'created_at', public.hr_utc(t),
    'last_processed', public.hr_last_processed(s), 'sources', src, 'receipts', rec, 'months', (SELECT COALESCE(jsonb_agg(x.v ->> 'month' ORDER BY x.o), '[]'::jsonb) FROM jsonb_array_elements(mes) WITH ORDINALITY x(v, o)));
END $$;

CREATE OR REPLACE FUNCTION public.hr_batch_store(_batch uuid, _content text, _sha text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); b public.hr_batches; raw bytea; head text;
BEGIN
  SELECT * INTO b FROM public.hr_batches x WHERE x.organization_id = org AND x.direction = 'SRV_HR' AND x.id = _batch AND x.state = 'DRAFT' FOR UPDATE;
  IF b.id IS NULL THEN RAISE EXCEPTION 'Rozpracovaná dávka už neplatí. Vytvorte ju znova.'; END IF;
  IF _content IS NULL OR length(_content) > 70000000 THEN RAISE EXCEPTION 'Dávka je príliš veľká (najviac 50 MB)'; END IF;
  raw := decode(_content, 'base64');
  IF encode(sha256(raw), 'hex') IS DISTINCT FROM _sha THEN RAISE EXCEPTION 'Dávka sa neuložila celá. Vytvorte ju znova.'; END IF;
  -- hlavička musí patriť tejto dávke; prvých 700 bajtov je vždy ASCII
  head := encode(substring(raw FROM 1 FOR 700), 'escape');
  IF position(E'#DOCHS-DAVKA;1\nkind=BATCH\norganization_id=' || org || E'\nstream=' || b.stream || E'\ndirection=SRV_HR\ngeneration=' || b.generation || E'\nseq=' || b.seq || E'\nbatch_id=' || b.id
      || E'\ncreated_at=' || public.hr_utc(b.created_at) || E'\n' IN head) <> 1 THEN RAISE EXCEPTION 'Hlavička dávky nesedí. Vytvorte ju znova.'; END IF;
  UPDATE public.hr_batches x SET state = 'PREPARED', content = _content, sha256 = _sha, size = length(raw) WHERE (x.organization_id, x.stream, x.direction, x.id) = (b.organization_id, b.stream, b.direction, b.id);
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.batch_created', org::text,
    jsonb_build_object('stream', b.stream, 'seq', b.seq, 'batch_id', b.id, 'sha256', _sha, 'months', (SELECT jsonb_agg(x.v ->> 'month') FROM jsonb_array_elements(b.months) x(v))));
END $$;

-- Vydá uloženú dávku (vždy tie isté bajty). Prvé stiahnutie = odoslaná.
CREATE OR REPLACE FUNCTION public.hr_batch_download(_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); b public.hr_batches;
BEGIN
  SELECT * INTO b FROM public.hr_batches x WHERE x.organization_id = org AND x.direction = 'SRV_HR' AND x.id = _batch FOR UPDATE;
  IF b.id IS NULL OR b.content IS NULL THEN RAISE EXCEPTION 'Dávka sa už nedá stiahnuť (HR ju spracovalo alebo je prekonaná novšou).'; END IF;
  UPDATE public.hr_batches x SET state = CASE WHEN x.state = 'PREPARED' THEN 'SENT' ELSE x.state END, sent_at = COALESCE(x.sent_at, now()) WHERE (x.organization_id, x.stream, x.direction, x.id) = (b.organization_id, b.stream, b.direction, b.id);
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.batch_sent', org::text, jsonb_build_object('stream', b.stream, 'seq', b.seq, 'batch_id', b.id, 'again', b.sent_at IS NOT NULL));
  RETURN jsonb_build_object('stream', b.stream, 'seq', b.seq, 'batch_id', b.id, 'sha256', b.sha256, 'content', b.content);
END $$;

-- Údaje na samostatný súbor s potvrdeniami.
CREATE OR REPLACE FUNCTION public.hr_receipt_prepare(_stream text DEFAULT 'HR1') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); s public.hr_streams; rec jsonb;
BEGIN
  s := public.hr_stream_lock(org, _stream); rec := public.hr_pending_receipts(org, _stream);
  IF rec = '[]'::jsonb THEN RAISE EXCEPTION 'Nie je čo potvrdiť: HR už o všetkých dávkach vie.'; END IF;
  RETURN jsonb_build_object('kind', 'RECEIPT', 'organization_id', org, 'stream', _stream, 'direction', 'SRV_HR', 'generation', s.generation, 'seq', 0, 'batch_id', gen_random_uuid(),
    'created_at', public.hr_utc(now()), 'last_processed', public.hr_last_processed(s), 'sources', '[]'::jsonb, 'receipts', rec);
END $$;

-- ===================================================================================================== 6. dávka z HR
-- status: preview, processed, already, superseded, rejected, generation (HR má nové označenie, treba potvrdiť), receipts (súbor len s potvrdeniami).
-- Chyba v obsahu = výnimka a nič sa nezapíše; správca ju môže odmietnuť cez hr_batch_reject.
CREATE OR REPLACE FUNCTION public.hr_batch_accept(_head jsonb, _sha text, _closures jsonb DEFAULT NULL, _config jsonb DEFAULT NULL, _dry_run boolean DEFAULT true,
  _config_from date DEFAULT NULL, _new_generation boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  org uuid := public.settings_admin_org(); s public.hr_streams; b public.hr_batches; st text; why text := '-'; n int := 0; c1 jsonb; c2 jsonb; rec jsonb; top int; gen text; novy int := 0; stary int := 0; zle int := 0;
BEGIN
  IF _dry_run IS NULL THEN RAISE EXCEPTION 'Neplatná požiadavka'; END IF;
  PERFORM public.hr_head_check(_head, _sha, org);
  s := public.hr_stream_lock(org, _head ->> 'stream'); gen := _head ->> 'generation';
  IF (_head ->> 'created_at')::timestamptz > now() + interval '1 day' THEN RAISE EXCEPTION 'Dávka má čas v budúcnosti. Skontrolujte dátum a čas počítača s HR.'; END IF;

  IF gen = ANY (s.peer_old_generations) THEN st := 'rejected'; why := 'GENERATION';
  ELSIF gen <> s.peer_generation THEN
    IF NOT COALESCE(_new_generation, false) THEN RETURN jsonb_build_object('status', 'generation'); END IF;
    IF NOT _dry_run THEN
      UPDATE public.hr_streams x SET peer_old_generations = x.peer_old_generations || x.peer_generation, peer_generation = gen, peer_seen_at = NULL WHERE x.organization_id = org AND x.stream = s.stream RETURNING * INTO s;
      INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.peer_generation', org::text, jsonb_build_object('stream', s.stream));
    END IF;
  ELSIF s.peer_generation IS NULL AND NOT _dry_run THEN
    UPDATE public.hr_streams x SET peer_generation = gen WHERE x.organization_id = org AND x.stream = s.stream RETURNING * INTO s;
  END IF;

  IF st IS NULL AND NOT _dry_run THEN
    n := public.hr_receipts_apply(s, _head);
    IF n > 0 THEN INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.batch_receipts', org::text, jsonb_build_object('stream', s.stream, 'changed', n)); END IF;
  END IF;
  IF _head ->> 'kind' = 'RECEIPT' THEN RETURN jsonb_build_object('status', COALESCE(st, 'receipts'), 'receipts', n); END IF;

  SELECT * INTO b FROM public.hr_batches x WHERE x.organization_id = org AND x.stream = s.stream AND x.direction = 'HR_SRV' AND x.id::text = _head ->> 'batch_id';
  IF b.state IN ('PROCESSED', 'SUPERSEDED') AND b.sha256 = _sha THEN
    RETURN jsonb_build_object('status', 'already', 'receipts', n, 'result', b.result, 'code', public.hr_receipt_code(b.id, b.sha256, b.state));
  END IF;
  SELECT max(x.seq) INTO top FROM public.hr_batches x WHERE x.organization_id = org AND x.stream = s.stream AND x.direction = 'HR_SRV' AND x.generation::text = gen AND x.state = 'PROCESSED';
  IF st IS NULL AND (b.state IN ('PROCESSED', 'SUPERSEDED') OR top = (_head ->> 'seq')::int) THEN
    -- pôvodné potvrdenie dávky s tým istým číslom sa nesmie prepísať
    IF b.state IN ('PROCESSED', 'SUPERSEDED') THEN RETURN jsonb_build_object('status', 'rejected', 'reason', 'DUPLICATE_SEQ', 'receipts', n); END IF;
    st := 'rejected'; why := 'DUPLICATE_SEQ';
  ELSIF st IS NULL AND top > (_head ->> 'seq')::int THEN st := 'superseded'; END IF;

  IF st IS NULL THEN
    IF _closures IS NULL AND _config IS NULL THEN RAISE EXCEPTION 'Dávka neobsahuje údaje'; END IF;
    IF _closures IS NOT NULL THEN
      c1 := public.import_hr_data(_closures, _dry_run);
      novy := COALESCE((c1 ->> 'closed')::int, 0) + COALESCE((c1 ->> 'reopened')::int, 0) + (SELECT COALESCE(sum((c1 #>> ARRAY[a, k])::int), 0) FROM unnest(ARRAY['absences', 'client_punches', 'overtime_orders']) a, unnest(ARRAY['new', 'changed', 'removed']) k);
      stary := COALESCE((c1 ->> 'closures_unchanged')::int, 0); zle := COALESCE((c1 ->> 'unknown_count')::int, 0);
    END IF;
    IF _config IS NOT NULL THEN
      c2 := public.settings_import_access(_config, _dry_run, _config_from, true);
      IF c2 ->> 'status' = 'unchanged' THEN stary := stary + 1; ELSE novy := novy + 1; END IF;
    END IF;
    st := CASE WHEN _dry_run THEN 'preview' ELSE 'processed' END;
  END IF;
  IF _dry_run THEN RETURN jsonb_build_object('status', st, 'reason', why, 'closures', c1, 'config', c2); END IF;

  rec := jsonb_build_object('sha256', _sha, 'result', upper(st), 'at', public.hr_utc(now()), 'new', novy, 'known', stary, 'waiting', 0, 'failed', zle, 'reason', why);
  INSERT INTO public.hr_batches AS x (organization_id, stream, direction, id, generation, seq, created_at, state, sha256, result, done_at, created_by)
  VALUES (org, s.stream, 'HR_SRV', (_head ->> 'batch_id')::uuid, gen::uuid, (_head ->> 'seq')::int, (_head ->> 'created_at')::timestamptz, upper(st), _sha, rec, now(), auth.uid())
  ON CONFLICT (organization_id, stream, direction, id) DO UPDATE SET state = EXCLUDED.state, sha256 = EXCLUDED.sha256, result = EXCLUDED.result, done_at = now(), receipt_confirmed = false, created_by = EXCLUDED.created_by;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.batch_' || st, org::text, jsonb_build_object('stream', s.stream, 'seq', (_head ->> 'seq')::int, 'batch_id', _head ->> 'batch_id') || (rec - 'at'));
  RETURN jsonb_build_object('status', st, 'reason', why, 'closures', c1, 'config', c2, 'receipts', n, 'result', rec, 'code', public.hr_receipt_code((_head ->> 'batch_id')::uuid, _sha, upper(st)));
END $$;

-- Správca odmietne dávku, ktorá sa nedá použiť (chyba v obsahu), aby o tom HR vedela.
CREATE OR REPLACE FUNCTION public.hr_batch_reject(_head jsonb, _sha text, _reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); s public.hr_streams; rec jsonb;
BEGIN
  PERFORM public.hr_head_check(_head, _sha, org);
  IF _head ->> 'kind' <> 'BATCH' OR _reason IS NULL OR _reason NOT IN ('CONTENT', 'GENERATION', 'INTERNAL') THEN RAISE EXCEPTION 'Neplatná požiadavka'; END IF;
  s := public.hr_stream_lock(org, _head ->> 'stream');
  IF EXISTS (SELECT 1 FROM public.hr_batches x WHERE x.organization_id = org AND x.stream = s.stream AND x.direction = 'HR_SRV' AND x.id::text = _head ->> 'batch_id' AND x.state IN ('PROCESSED', 'SUPERSEDED')) THEN
    RAISE EXCEPTION 'Dávka je už vybavená, odmietnuť sa nedá.';
  END IF;
  rec := jsonb_build_object('sha256', _sha, 'result', 'REJECTED', 'at', public.hr_utc(now()), 'new', 0, 'known', 0, 'waiting', 0, 'failed', 0, 'reason', _reason);
  INSERT INTO public.hr_batches AS x (organization_id, stream, direction, id, generation, seq, created_at, state, sha256, result, done_at, created_by)
  VALUES (org, s.stream, 'HR_SRV', (_head ->> 'batch_id')::uuid, (_head ->> 'generation')::uuid, (_head ->> 'seq')::int, (_head ->> 'created_at')::timestamptz, 'REJECTED', _sha, rec, now(), auth.uid())
  ON CONFLICT (organization_id, stream, direction, id) DO UPDATE SET state = 'REJECTED', sha256 = EXCLUDED.sha256, result = EXCLUDED.result, done_at = now(), receipt_confirmed = false, created_by = EXCLUDED.created_by;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.batch_rejected', org::text, jsonb_build_object('stream', s.stream, 'seq', (_head ->> 'seq')::int, 'batch_id', _head ->> 'batch_id', 'reason', _reason));
  RETURN jsonb_build_object('status', 'rejected', 'reason', _reason, 'code', public.hr_receipt_code((_head ->> 'batch_id')::uuid, _sha, 'REJECTED'));
END $$;

-- Ručné potvrdenie kódom, ktorý ukáže HR po spracovaní. Vráti výsledok, ktorý kód znamená.
CREATE OR REPLACE FUNCTION public.hr_batch_confirm(_batch uuid, _code text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); b public.hr_batches; k text := translate(upper(regexp_replace(COALESCE(_code, ''), '[\s-]', '', 'g')), 'OIL', '011'); r text; v text;
BEGIN
  SELECT * INTO b FROM public.hr_batches x WHERE x.organization_id = org AND x.direction = 'SRV_HR' AND x.id = _batch AND x.sha256 IS NOT NULL;
  IF b.id IS NULL THEN RAISE EXCEPTION 'Dávka neexistuje'; END IF;
  PERFORM public.hr_stream_lock(org, b.stream);
  SELECT * INTO b FROM public.hr_batches x WHERE (x.organization_id, x.stream, x.direction, x.id) = (b.organization_id, b.stream, b.direction, b.id);
  FOREACH v IN ARRAY ARRAY['PROCESSED', 'SUPERSEDED', 'REJECTED'] LOOP IF replace(public.hr_receipt_code(b.id, b.sha256, v), '-', '') = k THEN r := v; END IF; END LOOP;
  IF r IS NULL THEN RAISE EXCEPTION 'Kód k tejto dávke nepatrí. Skontrolujte číslo dávky a prepis kódu.'; END IF;
  IF b.state IN ('PROCESSED', 'SUPERSEDED') THEN RETURN b.state; END IF;
  IF r = 'REJECTED' THEN
    UPDATE public.hr_batches x SET state = r, result = jsonb_build_object('sha256', b.sha256, 'result', r, 'at', public.hr_utc(now())) WHERE (x.organization_id, x.stream, x.direction, x.id) = (b.organization_id, b.stream, b.direction, b.id);
  ELSE PERFORM public.hr_batch_finish(b, r, now(), NULL); END IF;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'hr.batch_confirmed', org::text, jsonb_build_object('stream', b.stream, 'seq', b.seq, 'batch_id', b.id, 'result', r));
  RETURN r;
END $$;

-- ===================================================================================================== 7. prehľad pre správcu
CREATE OR REPLACE FUNCTION public.hr_transfer_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org();
BEGIN
  RETURN jsonb_build_object(
    'streams', COALESCE((SELECT jsonb_agg(jsonb_build_object('stream', s.stream, 'enabled', s.enabled, 'from_month', to_char(s.from_month, 'YYYY-MM'), 'restored', s.restored, 'resend_all', s.resend_all,
        'peer_seen_at', s.peer_seen_at, 'pending_receipts', jsonb_array_length(public.hr_pending_receipts(org, s.stream)),
        'overdue', (SELECT count(*) FROM public.hr_batches b WHERE b.organization_id = org AND b.stream = s.stream AND b.state IN ('SENT', 'RECEIVED', 'REJECTED') AND b.sent_at < now() - interval '3 days')) ORDER BY s.stream)
      FROM public.hr_streams s WHERE s.organization_id = org), '[]'::jsonb),
    'kiosks', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', k.id, 'label', k.label, 'last_contact', COALESCE(k.waiting_at, k.last_seen_at), 'waiting', k.waiting) ORDER BY k.label, k.id)
      FROM public.kiosks k WHERE k.organization_id = org AND k.status = 'active'), '[]'::jsonb),
    'batches', COALESCE((SELECT jsonb_agg(jsonb_build_object('stream', b.stream, 'direction', b.direction, 'batch_id', b.id, 'seq', b.seq, 'created_at', b.created_at, 'state', b.state, 'size', b.size,
        'sent_at', b.sent_at, 'done_at', b.done_at, 'result', b.result - 'sha256', 'downloadable', b.content IS NOT NULL,
        'months', (SELECT COALESCE(jsonb_agg(jsonb_build_object('month', x.v ->> 'month', 'final', x.v -> 'final')), '[]'::jsonb) FROM jsonb_array_elements(b.months) x(v)),
        'code', CASE WHEN b.direction = 'HR_SRV' THEN public.hr_receipt_code(b.id, b.sha256, b.state) END,
        'overdue', b.state IN ('SENT', 'RECEIVED', 'REJECTED') AND COALESCE(b.sent_at < now() - interval '3 days', false)) ORDER BY b.created_at DESC, b.id)
      FROM (SELECT * FROM public.hr_batches x WHERE x.organization_id = org AND x.state <> 'DRAFT' ORDER BY x.created_at DESC, x.id LIMIT 40) b), '[]'::jsonb));
END $$;

-- ===================================================================================================== 8. prenos organizácie
DO $uprava$
DECLARE def text; lbl text;
BEGIN
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  IF position('hr_batches' IN def) = 0 THEN
    lbl := ') v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord';
    EXECUTE pg_temp.zamen_raz(def, lbl, ',(39, ''public.hr_streams'', NULL, ''organization_id = $1'', ''stream'', ''rows'', ''{}'', ''{}''),(40, ''public.hr_batches'', NULL, ''organization_id = $1'', ''stream, direction, id'', ''rows'', ''{}'', ''{}'') ' || lbl, 'org_transfer.spec()');
  END IF;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  IF position('hr_batches' IN def) = 0 THEN
    lbl := '(''public.hr_overtime_orders'', ''user_id'', ''owner'')';
    EXECUTE pg_temp.zamen_raz(def, lbl, lbl || ', (''public.hr_streams'', ''organization_id'', ''org''), (''public.hr_streams'', ''generation'', ''own''), (''public.hr_batches'', ''organization_id'', ''org''), (''public.hr_batches'', ''id'', ''own''), (''public.hr_batches'', ''generation'', ''own''), (''public.hr_batches'', ''stream'', ''own''), (''public.hr_batches'', ''created_by'', ''user_loose'')', 'org_transfer.import_refs()');
  END IF;
END
$uprava$;

-- ===================================================================================================== 9. práva
REVOKE ALL ON FUNCTION public.kiosk_queue_report(text, int), public.hr_utc(timestamptz), public.hr_receipt_code(uuid, text, text), public.hr_stream_lock(uuid, text), public.hr_batch_months(public.hr_streams, jsonb, timestamptz),
  public.hr_batch_finish(public.hr_batches, text, timestamptz, jsonb), public.hr_receipts_apply(public.hr_streams, jsonb), public.hr_head_check(jsonb, text, uuid), public.hr_pending_receipts(uuid, text), public.hr_last_processed(public.hr_streams),
  public.hr_transfer_set(boolean, date, text), public.hr_transfer_new_generation(text, boolean), public.hr_batch_prepare(text), public.hr_batch_store(uuid, text, text), public.hr_batch_download(uuid), public.hr_receipt_prepare(text),
  public.hr_batch_accept(jsonb, text, jsonb, jsonb, boolean, date, boolean), public.hr_batch_reject(jsonb, text, text), public.hr_batch_confirm(uuid, text), public.hr_transfer_overview() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_queue_report(text, int) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.hr_transfer_set(boolean, date, text), public.hr_transfer_new_generation(text, boolean), public.hr_batch_prepare(text), public.hr_batch_store(uuid, text, text), public.hr_batch_download(uuid),
  public.hr_receipt_prepare(text), public.hr_batch_accept(jsonb, text, jsonb, jsonb, boolean, date, boolean), public.hr_batch_reject(jsonb, text, text), public.hr_batch_confirm(uuid, text), public.hr_transfer_overview() TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
