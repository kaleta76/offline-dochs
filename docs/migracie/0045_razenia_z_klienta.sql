-- 0045: razenia z klienta v Accesse sa ukážu zamestnancovi v Môj mesiac (súbor dochs_closures.json, kontrakt 1.8.0). Rozhodnuté 29. 12. 2026.
--
-- Prečo: kto razí v klientovi, alebo v ten istý deň na kiosku aj v klientovi, svoje razenia v aplikácii nevidel a mesiac mu vychádzal neúplný.
-- Ako: HR Access (2.26.0) pridá do súboru platné razenia z klienta. Uložia sa oddelene od razení aplikácie; mesiac ich vráti v kľúči „hr“ ako „punches“.
--   Za mesiace súboru je zoznam úplný a nahradí predošlý; starší súbor sa nepoužije. Záväzný ostáva výpočet v HR.
--
-- Čo sa mení:
--   * nová tabuľka hr_client_punches (RLS zapnuté, žiadne priame práva), stĺpce hr_imports.client_from a client_to,
--   * nová interná funkcia hr_import_client; import_hr_data pozná časť client_punches; hr_month_data vracia navyše „punches“ (starší klient ich ignoruje),
--   * org_transfer.spec() a import_refs() poznajú novú tabuľku.
--
-- Vplyv: punches, profiles, hash reťaz, export razení ani access/ sa nemenia. Razenia z klienta sa do punches nikdy nezapíšu, takže sa nevrátia do HR ani nezapočítajú dvakrát.
-- Riziká: časy razení vidí len ten, kto smie vidieť mesiac zamestnanca. Súbor nie je podpísaný, prijatie je v audite (počty, bez osobných čísel).
--
-- Predpoklady: 0040. Opakovateľná. Po opätovnom spustení 0040 treba 0045 spustiť znova. PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md), neprebieha export organizácie.
-- Poradie: migrácia, aplikácia, HR Access 2.26.0. Návrat: 0045_spat_zachranny.sql (pred návratom 0040). Pred prenosom organizácie treba 0045 na oboch serveroch.
-- Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regclass('public.hr_imports') IS NULL OR to_regprocedure('public.import_hr_data(jsonb,boolean)') IS NULL OR to_regprocedure('public.hr_month_data(uuid,date)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0045 potrebuje migráciu 0040. Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0045 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Migrácia 0045: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

-- ===================================================================================================== 1. tabuľka
CREATE TABLE IF NOT EXISTS public.hr_client_punches (
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  at timestamp NOT NULL,                  -- miestny čas razenia (Europe/Bratislava)
  code text NOT NULL CHECK (code ~ '^[A-Z][A-Z0-9_]{0,19}$'),
  direction text NOT NULL CHECK (direction IN ('IN', 'OUT')),
  PRIMARY KEY (user_id, at, code, direction)
);
COMMENT ON TABLE public.hr_client_punches IS 'Migrácia 0045: razenia z klienta v Accesse, ktoré HR prijalo. Len na zobrazenie a orientačný výpočet; zapisuje import_hr_data, číta hr_month_data. Do exportu razení nepatria.';
ALTER TABLE public.hr_client_punches ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hr_client_punches FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.hr_client_punches TO service_role;
ALTER TABLE public.hr_imports ADD COLUMN IF NOT EXISTS client_from date, ADD COLUMN IF NOT EXISTS client_to date;   -- NULL = súbor razenia z klienta nemal alebo bol starší

-- ===================================================================================================== 2. čítanie
CREATE OR REPLACE FUNCTION public.hr_month_data(_uid uuid, _m date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE m date := date_trunc('month', _m)::date; c public.hr_closures; ab jsonb; outs jsonb; pu jsonb;
BEGIN
  IF _uid IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO c FROM public.hr_closures x WHERE x.user_id = _uid AND x.closed AND x.year = extract(year FROM m)::int AND x.month = extract(month FROM m)::int;
  SELECT jsonb_agg(jsonb_build_object('day', to_char(a.day, 'YYYY-MM-DD'), 'items', a.items) ORDER BY a.day) INTO ab
    FROM public.hr_absences a WHERE a.user_id = _uid AND a.day >= m AND a.day < (m + interval '1 month')::date;
  SELECT jsonb_agg(jsonb_build_object('at', to_char(k.at AT TIME ZONE 'Europe/Bratislava' AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'code', k.code, 'direction', k.direction)
      ORDER BY k.at, k.code, k.direction) INTO pu
    FROM public.hr_client_punches k WHERE k.user_id = _uid AND k.at >= m AND k.at < (m + interval '1 month');
  IF c.user_id IS NULL AND ab IS NULL AND pu IS NULL THEN RETURN NULL; END IF;
  IF c.user_id IS NOT NULL THEN
    SELECT COALESCE(jsonb_agg(p.id ORDER BY p.client_time, p.id), '[]'::jsonb) INTO outs FROM public.punches p
     WHERE p.user_id = _uid AND p.voided_at IS NULL AND p.client_time >= m::timestamp AT TIME ZONE 'Europe/Bratislava'
       AND p.client_time < (m + interval '1 month')::timestamp AT TIME ZONE 'Europe/Bratislava' AND NOT p.client_uuid::text = ANY (c.counted);
  END IF;
  RETURN jsonb_build_object('absences', COALESCE(ab, '[]'::jsonb), 'punches', COALESCE(pu, '[]'::jsonb),
    'closure', CASE WHEN c.user_id IS NULL THEN NULL ELSE jsonb_build_object('changed_at', to_char(c.changed_at, 'YYYY-MM-DD"T"HH24:MI:SS'), 'report_code', c.report_code,
      'worked_min', c.worked_min, 'expected_min', c.expected_min, 'balance_min', c.balance_min, 'days', c.days, 'outside', outs) END);
END $$;

-- ===================================================================================================== 3. prijatie časti client_punches
-- Volá ju len import_hr_data (oprávnenie, zámok aj náhľad rieši ona). NULL = súbor túto časť nemá. Chybný údaj = výnimka, neprijme sa nič.
CREATE OR REPLACE FUNCTION public.hr_import_client(_doc jsonb, _org uuid, _ver text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  c jsonb := _doc -> 'client_punches'; mf text; mt text; fr timestamp; till timestamp; last_ver text; older boolean; zle bigint;
  n_total int; n_new int := 0; n_removed int := 0; unk jsonb;
BEGIN
  IF NOT _doc ? 'client_punches' THEN RETURN NULL; END IF;
  PERFORM public.hr_check_keys(c, ARRAY['from_month', 'to_month', 'items'], '{}', 'časť razení z klienta');
  mf := c ->> 'from_month'; mt := c ->> 'to_month';
  IF COALESCE(mf, '') !~ '^(20[0-9]{2}|2100)-(0[1-9]|1[0-2])$' OR COALESCE(mt, '') !~ '^(20[0-9]{2}|2100)-(0[1-9]|1[0-2])$' OR mf > mt OR jsonb_typeof(c -> 'items') <> 'array' THEN
    RAISE EXCEPTION 'Súbor z HR: neplatný rozsah razení z klienta';
  END IF;
  fr := (mf || '-01')::timestamp; till := (mt || '-01')::timestamp + interval '1 month';

  -- celý zoznam naraz (môže mať desaťtisíce riadkov); CASE drží poradie kontrol, aby sa neplatný text nikdy nepretypoval
  SELECT min(x.o) INTO zle FROM jsonb_array_elements(c -> 'items') WITH ORDINALITY x(v, o)
   WHERE NOT CASE
     WHEN jsonb_typeof(x.v) <> 'object' THEN false
     WHEN NOT x.v ?& ARRAY['personnel_number', 'at', 'code', 'direction'] OR (SELECT count(*) FROM jsonb_object_keys(x.v)) <> 4 THEN false
     WHEN jsonb_typeof(x.v -> 'personnel_number') <> 'string' OR x.v ->> 'personnel_number' !~ '^[0-9A-Za-z]{1,20}$' THEN false
     WHEN COALESCE(x.v ->> 'code', '') !~ '^[A-Z][A-Z0-9_]{0,19}$' OR COALESCE(x.v ->> 'direction', '') NOT IN ('IN', 'OUT') THEN false
     WHEN COALESCE(x.v ->> 'at', '') !~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]$' THEN false
     WHEN left(x.v ->> 'at', 7) NOT BETWEEN mf AND mt THEN false
     ELSE substr(x.v ->> 'at', 9, 2)::int <= extract(day FROM (left(x.v ->> 'at', 7) || '-01')::date + interval '1 month' - interval '1 day')
   END;
  IF zle IS NOT NULL THEN RAISE EXCEPTION 'Súbor z HR: razenie z klienta č. % má neplatné údaje', zle; END IF;
  n_total := jsonb_array_length(c -> 'items');
  IF public.hr_int(_doc #> '{counts,client_punches}', 0, 999999999) IS DISTINCT FROM n_total THEN RAISE EXCEPTION 'Súbor z HR nie je úplný (nesedia počty). Vytvorte ho znova.'; END IF;
  IF (SELECT count(DISTINCT x.v) FROM jsonb_array_elements(c -> 'items') x(v)) <> n_total THEN RAISE EXCEPTION 'Súbor z HR: razenie z klienta je v súbore dvakrát'; END IF;

  SELECT max(h.closures_version) INTO last_ver FROM public.hr_imports h WHERE h.organization_id = _org AND h.client_from IS NOT NULL;
  older := COALESCE(last_ver > _ver, false);
  CREATE TEMP TABLE hr_osoby ON COMMIT DROP AS SELECT q.pn, public.hr_user(_org, q.pn) AS user_id FROM (SELECT DISTINCT x.v ->> 'personnel_number' AS pn FROM jsonb_array_elements(c -> 'items') x(v)) q;
  CREATE TEMP TABLE hr_raz ON COMMIT DROP AS SELECT o.user_id, (x.v ->> 'at')::timestamp AS at, x.v ->> 'code' AS code, x.v ->> 'direction' AS direction
    FROM jsonb_array_elements(c -> 'items') x(v) JOIN hr_osoby o ON o.pn = x.v ->> 'personnel_number' WHERE o.user_id IS NOT NULL;
  SELECT COALESCE(jsonb_agg(o.pn ORDER BY o.pn), '[]'::jsonb) INTO unk FROM hr_osoby o WHERE o.user_id IS NULL;
  IF NOT older THEN
    DELETE FROM public.hr_client_punches k USING public.profiles p WHERE p.id = k.user_id AND p.organization_id = _org AND k.at >= fr AND k.at < till
      AND NOT EXISTS (SELECT 1 FROM hr_raz r WHERE (r.user_id, r.at, r.code, r.direction) = (k.user_id, k.at, k.code, k.direction));
    GET DIAGNOSTICS n_removed = ROW_COUNT;
    INSERT INTO public.hr_client_punches (user_id, at, code, direction) SELECT r.user_id, r.at, r.code, r.direction FROM hr_raz r ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS n_new = ROW_COUNT;
  END IF;
  DROP TABLE hr_raz; DROP TABLE hr_osoby;
  RETURN jsonb_build_object('from', mf, 'to', mt, 'older', older, 'new', n_new, 'removed', n_removed, 'total', n_total, 'unknown', unk);
END $$;

DO $uprava$
DECLARE def text; lbl text;
BEGIN
  def := pg_get_functiondef('public.import_hr_data(jsonb,boolean)'::regprocedure);
  IF position('hr_import_client' IN def) = 0 THEN
    def := pg_temp.zamen_raz(def, $t$ARRAY['generated_at', 'absences'], 'súbor')$t$,
      $t$ARRAY['generated_at', 'absences', 'client_punches'], 'súbor')$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$THEN ARRAY['absence_days'] ELSE '{}'::text[] END, '{}', 'counts')$t$,
      $t$THEN ARRAY['absence_days'] ELSE '{}'::text[] END || CASE WHEN _doc ? 'client_punches' THEN ARRAY['client_punches'] ELSE '{}'::text[] END, '{}', 'counts')$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$outs int := 0; res jsonb;$t$,
      $t$outs int := 0; res jsonb; cl jsonb;$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$    unknown := ARRAY(SELECT DISTINCT x FROM unnest(unknown) x ORDER BY x);$t$,
      $t$    cl := public.hr_import_client(_doc, org, ver);
    unknown := ARRAY(SELECT DISTINCT x FROM (SELECT unnest(unknown) UNION SELECT jsonb_array_elements_text(cl -> 'unknown')) u(x) ORDER BY x);$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$      'unknown_count', cardinality(unknown),$t$,
      $t$      'client_punches', cl - 'unknown', 'unknown_count', cardinality(unknown),$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$absences_from, absences_to, closures, absence_days, imported_by)$t$,
      $t$absences_from, absences_to, client_from, client_to, closures, absence_days, imported_by)$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$CASE WHEN NOT older THEN till END, jsonb_array_length(_doc -> 'closures'), a_total, auth.uid());$t$,
      $t$CASE WHEN NOT older THEN till END, CASE WHEN NOT (cl ->> 'older')::boolean THEN (cl ->> 'from' || '-01')::date END,
      CASE WHEN NOT (cl ->> 'older')::boolean THEN ((cl ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END, jsonb_array_length(_doc -> 'closures'), a_total, auth.uid());$t$, 'import_hr_data');
    EXECUTE def;
  END IF;

  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  IF position('hr_client_punches' IN def) = 0 THEN
    lbl := ') v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord';
    EXECUTE pg_temp.zamen_raz(def, lbl, ',(37, ''public.hr_client_punches'', NULL, ''user_id = ANY({M})'', ''user_id, at, code, direction'', ''rows'', ''{}'', ''{}'') ' || lbl, 'org_transfer.spec()');
  END IF;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  IF position('hr_client_punches' IN def) = 0 THEN
    lbl := '(''public.hr_imports'', ''imported_by'', ''user_loose'')';
    EXECUTE pg_temp.zamen_raz(def, lbl, lbl || ', (''public.hr_client_punches'', ''user_id'', ''owner'')', 'org_transfer.import_refs()');
  END IF;
END
$uprava$;

-- ===================================================================================================== 4. práva
REVOKE ALL ON FUNCTION public.hr_import_client(jsonb, uuid, text), public.hr_month_data(uuid, date) FROM PUBLIC, anon, authenticated;

NOTIFY pgrst, 'reload schema';
