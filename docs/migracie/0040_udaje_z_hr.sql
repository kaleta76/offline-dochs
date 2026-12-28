-- 0040: údaje z HR Accessu v aplikácii (súbor dochs_closures.json, kontrakt 1.7.0): uzavreté mesiace a neprítomnosti zadané alebo zmenené v HR. Rozhodnuté 28. 12. 2026.
--
-- Ako to funguje: správca nahrá súbor v Správe, najprv náhľad, potom prijatie; zapíše sa celý alebo vôbec. O všetkom rozhoduje funkcia import_hr_data.
--   * Uzavretý mesiac: aplikácia ukáže čísla z HR (súčty aj po dňoch) namiesto orientačných. Razenie sa prijme aj po uzávierke, ale je označené ako mimo uzávierky.
--     Nové žiadosti (oprava, zneplatnenie, neprítomnosť, zabudnuté razenie) za taký mesiac sa odmietnu. Znova otvorený mesiac sa vráti k orientačným číslam.
--   * Neprítomnosť z HR: za deň v súbore platí HR a celodenné razenie z aplikácie sa v ten deň nepočíta (razenie sa nemení). Za mesiace súboru je zoznam úplný.
--   * Poradie: uzávierka sa použije, len ak má vyššie state_seq; neprítomnosti len zo súboru, ktorý nie je starší než posledný prijatý.
--
-- Čo sa mení:
--   * nové tabuľky hr_closures, hr_absences, hr_imports (RLS zapnuté, žiadne priame práva; číta ich len databáza),
--   * nové funkcie: import_hr_data (správca) a interné hr_int, hr_check_keys, hr_closed, month_locked, hr_month_data, hr_guard_request,
--   * settings_for_month (0022) a kiosk_month_settings (0031) vracajú navyše kľúč „hr“ (starší klient ho ignoruje),
--   * is_closed sa nahradí month_locked v request_punch_void, kiosk_correction_request, kiosk_void_request, kiosk_forgot_request, kiosk_unverified_act,
--     absence_create, absence_cancel_core a absence_prolong; absence_overlap vidí aj neprítomnosti z HR,
--   * spúšťač na corrections odmietne novú čakajúcu žiadosť za mesiac uzavretý v HR; org_transfer.spec() a import_refs() poznajú nové tabuľky.
--
-- Vplyv: punches, profiles, month_closures, hash reťaz, export razení, contract/ ani access/ sa nemenia. is_closed ostáva, takže uzávierka v HR nikdy nezastaví razenie.
-- Do audit_log ide hr.imported (verzia súboru a počty, bez osobných čísel a bez druhov neprítomností).
--
-- Riziká: hr_absences obsahuje údaj o zdraví (druh a dni PN); zobrazí sa len tomu, kto smie vidieť mesiac zamestnanca. Kto má prístup k účtu správcu, môže nahrať
-- súbor s vymyslenými číslami (súbor nie je podpísaný); prijatie je preto v audite. Uzávierka v HR nezruší čakajúce žiadosti, vedúci ich smie rozhodnúť.
--
-- Predpoklady: 0022, 0031, 0032, 0037, 0039. Opakovateľná. PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md), neprebieha export organizácie.
-- Poradie: najprv migrácia, potom aplikácia. Návrat: 0040_spat_zachranny.sql. Pred prenosom organizácie treba 0040 na oboch serveroch.
-- Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regclass('public.absence_requests') IS NULL OR to_regprocedure('public.kiosk_month_settings(uuid,uuid,date)') IS NULL
     OR to_regprocedure('public.settings_for_month(date,uuid)') IS NULL OR to_regprocedure('public.settings_admin_org()') IS NULL
     OR to_regprocedure('public.absence_overlap(uuid,uuid,date,date,int,int,uuid)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0040 potrebuje migrácie 0022, 0031 a 0039. Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0040 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Migrácia 0040: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

-- ===================================================================================================== 1. tabuľky
CREATE TABLE IF NOT EXISTS public.hr_closures (
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  year int NOT NULL CHECK (year BETWEEN 2000 AND 2100),
  month int NOT NULL CHECK (month BETWEEN 1 AND 12),
  closed boolean NOT NULL,
  state_seq int NOT NULL CHECK (state_seq > 0),
  changed_at timestamp NOT NULL,          -- miestny čas počítača s HR Accessom
  report_code text,
  worked_min int, expected_min int, balance_min int,
  days jsonb,                             -- [{day, worked_min, expected_min, balance_min}] alebo NULL (súbor 1.6.0)
  counted text[],                         -- client_uuid razení, ktoré HR zarátalo
  imported_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, year, month),
  CHECK (NOT closed OR (worked_min IS NOT NULL AND expected_min IS NOT NULL AND balance_min IS NOT NULL AND counted IS NOT NULL))
);
CREATE TABLE IF NOT EXISTS public.hr_absences (
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  day date NOT NULL,
  items jsonb NOT NULL CHECK (jsonb_typeof(items) = 'array'),   -- [{interruption, minutes}]; prázdne = HR neprítomnosť z aplikácie neuznalo
  PRIMARY KEY (user_id, day)
);
CREATE TABLE IF NOT EXISTS public.hr_imports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  closures_version text NOT NULL,
  absences_from date, absences_to date,   -- NULL = súbor neprítomnosti nemal
  closures int NOT NULL, absence_days int NOT NULL,
  imported_by uuid, imported_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS hr_imports_org ON public.hr_imports (organization_id, closures_version DESC);
COMMENT ON TABLE public.hr_closures IS 'Migrácia 0040: stav uzávierok mesiacov z HR Accessu. Zapisuje len import_hr_data.';
COMMENT ON TABLE public.hr_absences IS 'Migrácia 0040: celodenné druhy, ktoré vznikli alebo sa zmenili v HR Accesse. Údaj o zdraví; zapisuje len import_hr_data, číta hr_month_data.';
ALTER TABLE public.hr_closures ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_absences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_imports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hr_closures, public.hr_absences, public.hr_imports FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.hr_closures, public.hr_absences, public.hr_imports TO service_role;

-- ===================================================================================================== 2. čítanie
CREATE OR REPLACE FUNCTION public.hr_closed(_uid uuid, _t timestamptz) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.hr_closures c WHERE c.user_id = _uid AND c.closed
    AND c.year = extract(year FROM _t AT TIME ZONE 'Europe/Bratislava')::int AND c.month = extract(month FROM _t AT TIME ZONE 'Europe/Bratislava')::int)
$$;
-- Pre nové žiadosti: mesiac uzavretý v aplikácii alebo v HR. Razenia sa riadia len is_closed.
CREATE OR REPLACE FUNCTION public.month_locked(_uid uuid, _t timestamptz) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$ SELECT public.is_closed(_uid, _t) OR public.hr_closed(_uid, _t) $$;

-- Údaje z HR pre mesiac zamestnanca: uzávierka (len uzavretý mesiac) s razeniami mimo nej a neprítomnosti. NULL = HR k mesiacu nič neposlalo. Oprávnenie overuje volajúci.
CREATE OR REPLACE FUNCTION public.hr_month_data(_uid uuid, _m date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE m date := date_trunc('month', _m)::date; c public.hr_closures; ab jsonb; outs jsonb;
BEGIN
  IF _uid IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO c FROM public.hr_closures x WHERE x.user_id = _uid AND x.closed AND x.year = extract(year FROM m)::int AND x.month = extract(month FROM m)::int;
  SELECT jsonb_agg(jsonb_build_object('day', to_char(a.day, 'YYYY-MM-DD'), 'items', a.items) ORDER BY a.day) INTO ab
    FROM public.hr_absences a WHERE a.user_id = _uid AND a.day >= m AND a.day < (m + interval '1 month')::date;
  IF c.user_id IS NULL AND ab IS NULL THEN RETURN NULL; END IF;
  IF c.user_id IS NOT NULL THEN
    SELECT COALESCE(jsonb_agg(p.id ORDER BY p.client_time, p.id), '[]'::jsonb) INTO outs FROM public.punches p
     WHERE p.user_id = _uid AND p.voided_at IS NULL AND p.client_time >= m::timestamp AT TIME ZONE 'Europe/Bratislava'
       AND p.client_time < (m + interval '1 month')::timestamp AT TIME ZONE 'Europe/Bratislava' AND NOT p.client_uuid::text = ANY (c.counted);
  END IF;
  RETURN jsonb_build_object('absences', COALESCE(ab, '[]'::jsonb),
    'closure', CASE WHEN c.user_id IS NULL THEN NULL ELSE jsonb_build_object('changed_at', to_char(c.changed_at, 'YYYY-MM-DD"T"HH24:MI:SS'), 'report_code', c.report_code,
      'worked_min', c.worked_min, 'expected_min', c.expected_min, 'balance_min', c.balance_min, 'days', c.days, 'outside', outs) END);
END $$;

-- ===================================================================================================== 3. prijatie súboru
-- Celé číslo z JSON v rozsahu, inak NULL.
CREATE OR REPLACE FUNCTION public.hr_int(_j jsonb, _lo int, _hi int) RETURNS int
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE WHEN jsonb_typeof(_j) = 'number' AND _j::text ~ '^-?[0-9]{1,9}$' AND _j::text::int BETWEEN _lo AND _hi THEN _j::text::int END
$$;
CREATE OR REPLACE FUNCTION public.hr_check_keys(_j jsonb, _req text[], _opt text[], _kde text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
BEGIN
  IF _j IS NULL OR jsonb_typeof(_j) <> 'object' THEN RAISE EXCEPTION 'Súbor z HR: % musí byť objekt', _kde; END IF;
  IF NOT _j ?& _req THEN RAISE EXCEPTION 'Súbor z HR: % nemá všetky povinné údaje', _kde; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_object_keys(_j) k WHERE NOT k = ANY (_req || _opt)) THEN RAISE EXCEPTION 'Súbor z HR: % má neznámy údaj', _kde; END IF;
END $$;

-- _dry_run = náhľad: urobí to isté a zmeny vráti späť, takže čísla náhľadu sú presne tie, ktoré by vznikli. Chybný súbor = výnimka, nič sa nezapíše.
CREATE OR REPLACE FUNCTION public.import_hr_data(_doc jsonb, _dry_run boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  org uuid := public.settings_admin_org(); ver text; last_ver text; kde text; i int; j int; c jsonb; d jsonb; it jsonb; s text; pn text; uid uuid;
  y int; mo int; seq int; ts timestamp; w int; e int; b int; sw int; se int; sb int; prev int; dd int; dt date; fr date; till date; codes int[]; tot int;
  n_punch int := 0; unknown text[] := '{}'; cnt text[]; rc int; has_abs boolean; older boolean := false;
  r_closed int := 0; r_reopened int := 0; r_same int := 0; a_new int := 0; a_changed int := 0; a_removed int := 0; a_total int := 0; outs int := 0; res jsonb;
BEGIN
  IF _dry_run IS NULL THEN RAISE EXCEPTION 'Neplatná požiadavka'; END IF;
  IF octet_length(_doc::text) > 20000000 THEN RAISE EXCEPTION 'Súbor z HR je príliš veľký (najviac 20 MB)'; END IF;
  PERFORM public.hr_check_keys(_doc, ARRAY['schema_version', 'closures_version', 'organization_id', 'closures', 'counts'], ARRAY['generated_at', 'absences'], 'súbor');
  IF _doc -> 'schema_version' <> '1'::jsonb THEN RAISE EXCEPTION 'Súbor z HR: neznáma verzia formátu, treba novšiu aplikáciu'; END IF;
  IF lower(_doc ->> 'organization_id') IS DISTINCT FROM org::text THEN RAISE EXCEPTION 'Súbor z HR patrí inej organizácii'; END IF;
  ver := _doc ->> 'closures_version';
  IF ver !~ '^[0-9]{4}\.[0-9]{2}\.[0-9]{2}\.[0-9]{4}$' THEN RAISE EXCEPTION 'Súbor z HR: neplatné označenie verzie'; END IF;
  IF ver > to_char((now() + interval '1 day') AT TIME ZONE 'Europe/Bratislava', 'YYYY.MM.DD.HH24MI') THEN RAISE EXCEPTION 'Súbor z HR má čas v budúcnosti. Skontrolujte dátum a čas počítača s HR.'; END IF;
  IF jsonb_typeof(_doc -> 'closures') <> 'array' THEN RAISE EXCEPTION 'Súbor z HR: closures musí byť zoznam'; END IF;
  has_abs := _doc ? 'absences';
  PERFORM public.hr_check_keys(_doc -> 'counts', ARRAY['closures', 'counted_punches'] || CASE WHEN has_abs THEN ARRAY['absence_days'] ELSE '{}'::text[] END, '{}', 'counts');
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.organization_id = org AND t.state IN ('ready', 'exported')) THEN RAISE EXCEPTION 'Organizácia sa práve presúva na iný server. Skúste neskôr.'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('hr_import:' || org::text));

  IF EXISTS (SELECT 1 FROM jsonb_array_elements(_doc -> 'closures') x GROUP BY x.value ->> 'personnel_number', x.value ->> 'year', x.value ->> 'month' HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Súbor z HR: mesiac zamestnanca je v súbore dvakrát';
  END IF;

  BEGIN  -- podblok: náhľad sa na konci vráti späť
    -- cez dopyt, nie _doc -> i: súbor by sa pre každý záznam rozbaľoval znova (300 ľudí za rok = minúty)
    i := 0;
    FOR c IN SELECT x.value FROM jsonb_array_elements(_doc -> 'closures') WITH ORDINALITY x(value, o) ORDER BY x.o LOOP
      i := i + 1; kde := 'uzávierka č. ' || i;
      PERFORM public.hr_check_keys(c, ARRAY['personnel_number', 'year', 'month', 'state', 'state_seq', 'changed_at'],
        CASE WHEN c ->> 'state' = 'CLOSED' THEN ARRAY['totals', 'counted_punches', 'days', 'report_code'] ELSE '{}'::text[] END, kde);
      pn := c ->> 'personnel_number'; y := public.hr_int(c -> 'year', 2000, 2100); mo := public.hr_int(c -> 'month', 1, 12); seq := public.hr_int(c -> 'state_seq', 1, 1000000);
      IF jsonb_typeof(c -> 'personnel_number') <> 'string' OR pn !~ '^[0-9A-Za-z]{1,20}$' OR y IS NULL OR mo IS NULL OR seq IS NULL OR c ->> 'state' IS NULL OR c ->> 'state' NOT IN ('CLOSED', 'REOPENED')
         OR (seq % 2 = 1) <> (c ->> 'state' = 'CLOSED') THEN RAISE EXCEPTION 'Súbor z HR: % má neplatné údaje', kde; END IF;
      BEGIN
        IF c ->> 'changed_at' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$' THEN RAISE EXCEPTION 'x'; END IF;
        ts := (c ->> 'changed_at')::timestamp;
      EXCEPTION WHEN others THEN RAISE EXCEPTION 'Súbor z HR: % má neplatný čas zmeny', kde; END;
      w := NULL; e := NULL; b := NULL; cnt := NULL;
      IF c ->> 'state' = 'CLOSED' THEN
        PERFORM public.hr_check_keys(c -> 'totals', ARRAY['worked_min', 'expected_min', 'balance_min'], '{}', kde || ' (súčty)');
        w := public.hr_int(c #> '{totals,worked_min}', 0, 44640); e := public.hr_int(c #> '{totals,expected_min}', 0, 44640); b := public.hr_int(c #> '{totals,balance_min}', -44640, 44640);
        IF w IS NULL OR e IS NULL OR b IS NULL OR jsonb_typeof(c -> 'counted_punches') IS DISTINCT FROM 'array' OR (c ? 'report_code' AND length(COALESCE(c ->> 'report_code', '')) NOT BETWEEN 1 AND 25) THEN
          RAISE EXCEPTION 'Súbor z HR: % má neplatné súčty', kde;
        END IF;
        SELECT COALESCE(array_agg(lower(x)), '{}') INTO cnt FROM jsonb_array_elements_text(c -> 'counted_punches') x;
        IF cardinality(cnt) > 5000 OR EXISTS (SELECT 1 FROM unnest(cnt) x WHERE x IS NULL OR x !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
           OR (SELECT count(DISTINCT x) FROM unnest(cnt) x) <> cardinality(cnt) THEN RAISE EXCEPTION 'Súbor z HR: % má neplatný zoznam razení', kde; END IF;
        n_punch := n_punch + cardinality(cnt);
        IF c ? 'days' THEN
          IF jsonb_typeof(c -> 'days') <> 'array' OR jsonb_array_length(c -> 'days') = 0 THEN RAISE EXCEPTION 'Súbor z HR: % má neplatné dni', kde; END IF;
          sw := 0; se := 0; sb := 0; prev := 0;
          FOR d IN SELECT x.value FROM jsonb_array_elements(c -> 'days') WITH ORDINALITY x(value, o) ORDER BY x.o LOOP
            PERFORM public.hr_check_keys(d, ARRAY['day', 'worked_min', 'expected_min', 'balance_min'], '{}', kde || ' (deň)');
            dd := public.hr_int(d -> 'day', prev + 1, extract(day FROM make_date(y, mo, 1) + interval '1 month' - interval '1 day')::int);
            IF dd IS NULL OR public.hr_int(d -> 'worked_min', 0, 2880) IS NULL OR public.hr_int(d -> 'expected_min', 0, 1440) IS NULL OR public.hr_int(d -> 'balance_min', -1440, 2880) IS NULL THEN
              RAISE EXCEPTION 'Súbor z HR: % má neplatný deň', kde;
            END IF;
            prev := dd; sw := sw + (d ->> 'worked_min')::int; se := se + (d ->> 'expected_min')::int; sb := sb + (d ->> 'balance_min')::int;
          END LOOP;
          IF (sw, se, sb) <> (w, e, b) THEN RAISE EXCEPTION 'Súbor z HR: % má súčet dní iný než súčty mesiaca', kde; END IF;
        END IF;
      END IF;

      uid := public.hr_user(org, pn);
      IF uid IS NULL THEN IF NOT pn = ANY (unknown) THEN unknown := unknown || pn; END IF; CONTINUE; END IF;
      INSERT INTO public.hr_closures AS h (user_id, year, month, closed, state_seq, changed_at, report_code, worked_min, expected_min, balance_min, days, counted)
      VALUES (uid, y, mo, c ->> 'state' = 'CLOSED', seq, ts, c ->> 'report_code', w, e, b, c -> 'days', cnt)
      ON CONFLICT (user_id, year, month) DO UPDATE SET closed = EXCLUDED.closed, state_seq = EXCLUDED.state_seq, changed_at = EXCLUDED.changed_at, report_code = EXCLUDED.report_code,
        worked_min = EXCLUDED.worked_min, expected_min = EXCLUDED.expected_min, balance_min = EXCLUDED.balance_min, days = EXCLUDED.days, counted = EXCLUDED.counted, imported_at = now()
        WHERE h.state_seq < EXCLUDED.state_seq;
      GET DIAGNOSTICS rc = ROW_COUNT;
      IF rc = 0 THEN r_same := r_same + 1; ELSIF c ->> 'state' = 'CLOSED' THEN r_closed := r_closed + 1; ELSE r_reopened := r_reopened + 1; END IF;
      outs := outs + COALESCE(jsonb_array_length(public.hr_month_data(uid, make_date(y, mo, 1)) #> '{closure,outside}'), 0);
    END LOOP;
    IF public.hr_int(_doc #> '{counts,closures}', 0, 999999999) IS DISTINCT FROM jsonb_array_length(_doc -> 'closures') OR public.hr_int(_doc #> '{counts,counted_punches}', 0, 999999999) IS DISTINCT FROM n_punch THEN
      RAISE EXCEPTION 'Súbor z HR nie je úplný (nesedia počty). Vytvorte ho znova.';
    END IF;

    IF has_abs THEN
      PERFORM public.hr_check_keys(_doc -> 'absences', ARRAY['from_month', 'to_month', 'days'], '{}', 'časť neprítomností');
      IF COALESCE(_doc #>> '{absences,from_month}', '') !~ '^(20[0-9]{2}|2100)-(0[1-9]|1[0-2])$' OR COALESCE(_doc #>> '{absences,to_month}', '') !~ '^(20[0-9]{2}|2100)-(0[1-9]|1[0-2])$'
         OR (_doc #>> '{absences,from_month}') > (_doc #>> '{absences,to_month}') OR jsonb_typeof(_doc #> '{absences,days}') <> 'array' THEN RAISE EXCEPTION 'Súbor z HR: neplatný rozsah neprítomností'; END IF;
      fr := ((_doc #>> '{absences,from_month}') || '-01')::date;
      till := (((_doc #>> '{absences,to_month}') || '-01')::date + interval '1 month' - interval '1 day')::date;
      SELECT max(h.closures_version) INTO last_ver FROM public.hr_imports h WHERE h.organization_id = org AND h.absences_from IS NOT NULL;
      older := COALESCE(last_ver > ver, false);
      CREATE TEMP TABLE hr_nove (user_id uuid, day date, items jsonb, PRIMARY KEY (user_id, day)) ON COMMIT DROP;
      IF EXISTS (SELECT 1 FROM jsonb_array_elements(_doc #> '{absences,days}') x GROUP BY x.value ->> 'personnel_number', x.value ->> 'date' HAVING count(*) > 1) THEN
        RAISE EXCEPTION 'Súbor z HR: deň zamestnanca je medzi neprítomnosťami dvakrát';
      END IF;
      s := NULL;
      FOR d IN SELECT x.value FROM jsonb_array_elements(_doc #> '{absences,days}') x LOOP
        a_total := a_total + 1; kde := 'neprítomnosť č. ' || a_total;
        PERFORM public.hr_check_keys(d, ARRAY['personnel_number', 'date', 'items'], '{}', kde);
        pn := d ->> 'personnel_number'; dt := NULL;
        BEGIN
          IF d ->> 'date' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN dt := (d ->> 'date')::date; END IF;
        EXCEPTION WHEN others THEN dt := NULL; END;
        IF jsonb_typeof(d -> 'personnel_number') <> 'string' OR pn !~ '^[0-9A-Za-z]{1,20}$' OR dt IS NULL OR dt NOT BETWEEN fr AND till OR jsonb_typeof(d -> 'items') <> 'array' OR jsonb_array_length(d -> 'items') > 10 THEN
          RAISE EXCEPTION 'Súbor z HR: % má neplatné údaje', kde;
        END IF;
        codes := '{}'; tot := 0;
        FOR it IN SELECT x.value FROM jsonb_array_elements(d -> 'items') x LOOP
          PERFORM public.hr_check_keys(it, ARRAY['interruption', 'minutes'], '{}', kde);
          j := public.hr_int(it -> 'interruption', 2, 9999);
          IF j IS NULL OR j = ANY (codes) OR public.hr_int(it -> 'minutes', 0, 1440) IS NULL THEN RAISE EXCEPTION 'Súbor z HR: % má neplatný druh alebo minúty', kde; END IF;
          codes := codes || j; tot := tot + (it ->> 'minutes')::int;
        END LOOP;
        IF tot > 1440 THEN RAISE EXCEPTION 'Súbor z HR: % má viac než 24 hodín', kde; END IF;
        IF pn IS DISTINCT FROM s THEN uid := public.hr_user(org, pn); s := pn; END IF;
        IF uid IS NULL THEN IF NOT pn = ANY (unknown) THEN unknown := unknown || pn; END IF; ELSE INSERT INTO hr_nove VALUES (uid, dt, d -> 'items'); END IF;
      END LOOP;
      IF public.hr_int(_doc #> '{counts,absence_days}', 0, 999999999) IS DISTINCT FROM a_total THEN RAISE EXCEPTION 'Súbor z HR nie je úplný (nesedia počty). Vytvorte ho znova.'; END IF;
      IF NOT older THEN
        DELETE FROM public.hr_absences a USING public.profiles p WHERE p.id = a.user_id AND p.organization_id = org AND a.day BETWEEN fr AND till
          AND NOT EXISTS (SELECT 1 FROM hr_nove n WHERE n.user_id = a.user_id AND n.day = a.day);
        GET DIAGNOSTICS a_removed = ROW_COUNT;
        UPDATE public.hr_absences a SET items = n.items FROM hr_nove n WHERE n.user_id = a.user_id AND n.day = a.day AND n.items IS DISTINCT FROM a.items;
        GET DIAGNOSTICS a_changed = ROW_COUNT;
        INSERT INTO public.hr_absences (user_id, day, items) SELECT n.user_id, n.day, n.items FROM hr_nove n ON CONFLICT (user_id, day) DO NOTHING;
        GET DIAGNOSTICS a_new = ROW_COUNT;
      END IF;
      DROP TABLE hr_nove;
    END IF;

    unknown := ARRAY(SELECT DISTINCT x FROM unnest(unknown) x ORDER BY x);
    res := jsonb_build_object('status', CASE WHEN _dry_run THEN 'preview' ELSE 'imported' END, 'version', ver,
      'closed', r_closed, 'reopened', r_reopened, 'closures_unchanged', r_same, 'outside', outs,
      'absences', CASE WHEN has_abs THEN jsonb_build_object('from', to_char(fr, 'YYYY-MM'), 'to', to_char(till, 'YYYY-MM'), 'older', older, 'new', a_new, 'changed', a_changed, 'removed', a_removed, 'total', a_total) END,
      'unknown_count', cardinality(unknown), 'unknown', to_jsonb(unknown[1:20]));
    IF _dry_run THEN RAISE EXCEPTION USING ERRCODE = 'HR001', MESSAGE = 'náhľad'; END IF;
    INSERT INTO public.hr_imports (organization_id, closures_version, absences_from, absences_to, closures, absence_days, imported_by)
    VALUES (org, ver, CASE WHEN NOT older THEN fr END, CASE WHEN NOT older THEN till END, jsonb_array_length(_doc -> 'closures'), a_total, auth.uid());
    INSERT INTO public.audit_log (actor, action, target, details)
    VALUES (auth.uid(), 'hr.imported', org::text, res - 'unknown' - 'status');
  EXCEPTION WHEN SQLSTATE 'HR001' THEN NULL; END;
  RETURN res;
END $$;

-- Účet podľa osobného čísla v organizácii; NULL, ak nie je alebo nie je jednoznačný.
CREATE OR REPLACE FUNCTION public.hr_user(_org uuid, _pn text) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT (array_agg(p.id))[1] FROM public.profiles p WHERE p.organization_id = _org AND p.sap_id = _pn HAVING count(*) = 1
$$;

-- ===================================================================================================== 4. žiadosti za mesiac uzavretý v HR
CREATE OR REPLACE FUNCTION public.hr_guard_request() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF public.hr_closed(NEW.user_id, NEW.at_time) THEN RAISE EXCEPTION 'Mesiac je uzavretý v HR. Zmenu nahláste HR.'; END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS hr_guard_corrections ON public.corrections;
CREATE TRIGGER hr_guard_corrections BEFORE INSERT ON public.corrections FOR EACH ROW EXECUTE FUNCTION public.hr_guard_request();

DO $uprava$
DECLARE def text; lbl text; f text; n int;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.request_punch_void(bigint,text)', 'public.kiosk_correction_request(text,text,uuid,jsonb,text)', 'public.kiosk_void_request(text,text,uuid,bigint,text)',
      'public.kiosk_forgot_request(text,text,uuid,text,text,timestamptz)', 'public.kiosk_unverified_act(text,text,uuid,uuid,text)', 'public.absence_create(uuid,uuid,uuid,text,date,date,int,text)',
      'public.absence_cancel_core(uuid,uuid,uuid,date,boolean)', 'public.absence_prolong(uuid,uuid,uuid,date)'] LOOP
    IF to_regprocedure(f) IS NULL THEN RAISE EXCEPTION 'Migrácia 0040: chýba funkcia %. Nič sa nezmenilo.', f; END IF;
    def := pg_get_functiondef(to_regprocedure(f));
    IF position('month_locked(' IN def) = 0 THEN
      IF position('is_closed(' IN def) = 0 THEN RAISE EXCEPTION 'Migrácia 0040: % má inú podobu, než sa očakávalo. Nič sa nezmenilo. Pošlite výpis definície funkcie.', f; END IF;
      EXECUTE replace(def, 'public.is_closed(', 'public.month_locked(');
    END IF;
  END LOOP;

  def := pg_get_functiondef('public.absence_overlap(uuid,uuid,date,date,int,int,uuid)'::regprocedure);
  IF position('hr_absences' IN def) = 0 THEN
    lbl := 'OR EXISTS (SELECT 1 FROM public.punches p';
    EXECUTE pg_temp.zamen_raz(def, lbl, 'OR EXISTS (SELECT 1 FROM public.hr_absences h WHERE h.user_id = _uid AND h.day BETWEEN _from AND _to AND jsonb_array_length(h.items) > 0) ' || lbl, 'absence_overlap');
  END IF;

  lbl := '''closure'', CASE WHEN closed_at IS NULL THEN NULL ELSE jsonb_build_object(';
  def := pg_get_functiondef('public.settings_for_month(date,uuid)'::regprocedure);
  IF position('hr_month_data' IN def) = 0 THEN EXECUTE pg_temp.zamen_raz(def, lbl, '''hr'', public.hr_month_data(_user, m), ' || lbl, 'settings_for_month'); END IF;
  def := pg_get_functiondef('public.kiosk_month_settings(uuid,uuid,date)'::regprocedure);
  IF position('hr_month_data' IN def) = 0 THEN EXECUTE pg_temp.zamen_raz(def, lbl, '''hr'', public.hr_month_data(_uid, m), ' || lbl, 'kiosk_month_settings'); END IF;

  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  IF position('hr_closures' IN def) = 0 THEN
    lbl := ') v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord';
    EXECUTE pg_temp.zamen_raz(def, lbl, ',(34, ''public.hr_closures'', NULL, ''user_id = ANY({M})'', ''user_id, year, month'', ''rows'', ''{}'', ''{}''),(35, ''public.hr_absences'', NULL, ''user_id = ANY({M})'', ''user_id, day'', ''rows'', ''{}'', ''{}''),(36, ''public.hr_imports'', NULL, ''organization_id = $1'', ''imported_at, id'', ''rows'', ''{}'', ''{}'') ' || lbl, 'org_transfer.spec()');
  END IF;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  IF position('hr_closures' IN def) = 0 THEN
    lbl := '(''public.absence_requests'', ''id'', ''own'')';
    EXECUTE pg_temp.zamen_raz(def, lbl, lbl || ', (''public.hr_closures'', ''user_id'', ''owner''), (''public.hr_absences'', ''user_id'', ''owner''), (''public.hr_imports'', ''id'', ''own''), (''public.hr_imports'', ''organization_id'', ''org''), (''public.hr_imports'', ''imported_by'', ''user_loose'')', 'org_transfer.import_refs()');
  END IF;
END
$uprava$;

-- ===================================================================================================== 5. práva
REVOKE ALL ON FUNCTION public.hr_closed(uuid, timestamptz), public.month_locked(uuid, timestamptz), public.hr_month_data(uuid, date), public.hr_int(jsonb, int, int),
  public.hr_check_keys(jsonb, text[], text[], text), public.hr_user(uuid, text), public.hr_guard_request(), public.import_hr_data(jsonb, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.import_hr_data(jsonb, boolean) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
