-- 0031: kiosk – „Môj mesiac“ a žiadosti zamestnanca (oprava, zneplatnenie razenia) po priložení karty alebo po prihlásení PIN-om.
--
-- Čo pribudne (iba NOVÉ funkcie; žiadna tabuľka, stĺpec, politika RLS ani existujúca funkcia sa nemení):
--   * public.kiosk_month(_key, _fp, _login_id, _month)  – vstupy mesačného výpočtu pre zamestnanca, ktorého kiosk identifikoval (karta alebo PIN):
--     razenia mesiaca, čakajúce žiadosti o zneplatnenie a opravu, denný fond, nastavenia výpočtu a plán z Accessu. Výpočet samotný ostáva v aplikácii
--     (rovnaký kód ako „Môj mesiac“ v prehliadači); databáza vráti len vstupy. Len čítanie. Povolený je aktuálny a predchádzajúci mesiac.
--   * public.kiosk_correction_request(_key, _fp, _login_id, _items, _reason) – žiadosť o opravu v mene zamestnanca: jedno razenie (chýbajúci príchod či
--     odchod) alebo prerušenie „od – do“ (odchod s kódom prerušenia a návrat), vždy NARAZ (všetko alebo nič). Vznikne len čakajúca žiadosť, schvaľuje ju vedúci
--     ručne ako doteraz (kiosk nikdy nenastavuje auto_approved ani device_verified). Rovnaké pravidlá času ako kiosk_forgot_request (najviac 14 dní dozadu,
--     10 minút dopredu, nie v uzavretom mesiaci).
--   * public.kiosk_void_request(_key, _fp, _login_id, _punch_id, _reason) – žiadosť o zneplatnenie VLASTNÉHO razenia (najviac 14 dní staré, nie v uzavretom
--     mesiaci, nie už zneplatnené); schvaľuje ju vedúci cez decide_punch_void ako doteraz.
--   * public.kiosk_month_settings(_org, _uid, _m) a public.kiosk_month_plan(_org, _uid, _m) – interné čítanie nastavení a plánu pre kiosk. Sú to zrkadlá
--     settings_for_month (0022) a month_plan (0024) s explicitnou organizáciou a zamestnancom namiesto prihláseného používateľa (kiosk nemá prihlásenie).
--     Ak sa niekedy zmení pôvodná funkcia, treba zmeniť aj zrkadlo: test tools/sql_test/0031_testy.sql porovnáva výstup zrkadla so skutočnou settings_for_month.
--
-- Bezpečnosť: všetky tri funkcie kiosku (anon) overia kľúč kiosku (kiosk_by_key) a zamestnanca (kiosk_identify: karta alebo PIN-ová vstupenka; neaktívny alebo
-- zrušený je „not_valid“). Zamestnanec vidí a mení len SVOJE údaje (user_id sa berie z identifikácie, nikdy z parametra). Odpoveď „not_valid“ je jediná odpoveď na všetko
-- zlé. Kiosk_month dáva údaje po priložení karty bez PIN-u (rozhodnutie D1: prezeranie bez PIN-u); žiadosti vždy schvaľuje vedúci ručne.
-- Nové záznamy: corrections (status pending) cez kiosk_correction_insert z 0028; punch_void_requests (status pending, requested_by = zamestnanec); audit_log
-- (kiosk.correction_requested, void_requested s „via“: kiosk). Do auditu sa nezapisuje dôvod ani čas, len počet.
--
-- PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md). Migrácia je opakovateľná (CREATE OR REPLACE). Návrat: docs/migracie/0031_spat_zachranny.sql (zruší päť nových funkcií;
-- žiadosti, ktoré vznikli cez kiosk, ostávajú, sú to bežné riadky corrections a punch_void_requests).

DO $predpoklady$
BEGIN
  IF to_regprocedure('public.kiosk_by_key(text)') IS NULL OR to_regprocedure('public.kiosk_touch(uuid)') IS NULL
     OR to_regprocedure('public.kiosk_identify(public.kiosks,text,uuid)') IS NULL
     OR to_regprocedure('public.kiosk_correction_insert(uuid,text,text,timestamptz,text)') IS NULL
     OR to_regprocedure('public.kiosk_forgot_request(text,text,uuid,text,text,timestamptz)') IS NULL
     OR to_regprocedure('public.is_closed(uuid,timestamptz)') IS NULL OR to_regclass('public.punch_void_requests') IS NULL
     OR to_regclass('public.corrections') IS NULL OR to_regclass('public.absence_codes') IS NULL OR to_regclass('public.month_closures') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0031 potrebuje migrácie 0006, 0024 až 0028 (chýba funkcia alebo tabuľka). Nič sa nezmenilo.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deactivated_at') THEN
    RAISE EXCEPTION 'Migrácia 0031 potrebuje migráciu 0030 (deaktivácia účtu): bez nej by sa neaktívny zamestnanec dostal k svojmu mesiacu. Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('public.settings_version_for(uuid,date)') IS NULL OR to_regprocedure('public.settings_version_meta(uuid)') IS NULL
     OR to_regprocedure('public.settings_month_now()') IS NULL OR to_regprocedure('public.settings_num(text,integer,integer,integer,integer)') IS NULL
     OR to_regprocedure('public.settings_for_month(date,uuid)') IS NULL OR to_regprocedure('public.month_plan(date,uuid)') IS NULL
     OR to_regclass('public.settings_versions') IS NULL OR to_regclass('public.month_closure_snapshots') IS NULL OR to_regclass('public.employee_month_plan') IS NULL
     OR to_regclass('public.organization_settings') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0031 potrebuje migrácie 0022 a 0024 (verzie nastavení a plán mesiaca z Accessu). Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- ===================================================================================================== 1. interné čítanie nastavení a plánu
-- Zrkadlo settings_for_month (0022) pre zamestnanca _uid v organizácii _org: pri uzavretom mesiaci zamestnanca verzia pripnutá snímkou a snímka, inak verzia
-- platná pre mesiac. Bez kontroly prihlásenia (volá ju len kiosk_month po identifikácii zamestnanca).
CREATE OR REPLACE FUNCTION public.kiosk_month_settings(_org uuid, _uid uuid, _m date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  m date := date_trunc('month', _m)::date;
  vid uuid; snap public.month_closure_snapshots; closed_at timestamptz; cfg jsonb;
BEGIN
  SELECT c.closed_at INTO closed_at FROM public.month_closures c
   WHERE c.user_id = _uid AND c.year = extract(year FROM m)::int AND c.month = extract(month FROM m)::int;
  IF closed_at IS NOT NULL THEN
    SELECT * INTO snap FROM public.month_closure_snapshots s
     WHERE s.user_id = _uid AND s.year = extract(year FROM m)::int AND s.month = extract(month FROM m)::int AND s.organization_id = _org;
    vid := snap.settings_version_id;
  END IF;
  IF vid IS NULL THEN vid := public.settings_version_for(_org, m); END IF;
  IF vid IS NULL THEN RAISE EXCEPTION 'Organizácia nemá nastavenia výpočtu (spustite migráciu 0022 celú)'; END IF;
  SELECT v.config INTO cfg FROM public.settings_versions v WHERE v.id = vid AND v.organization_id = _org;
  RETURN jsonb_build_object(
    'month', to_char(m, 'YYYY-MM'),
    'version', public.settings_version_meta(vid),
    'config', cfg,
    'max_drift_min', public.settings_num((SELECT s.value FROM public.organization_settings s WHERE s.organization_id = _org AND s.key = 'MAX_ODCHYLKA_CASU_MIN'), 1, 0, 1440, 10),
    'closure', CASE WHEN closed_at IS NULL THEN NULL ELSE jsonb_build_object(
      'closed_at', closed_at, 'pinned', snap.user_id IS NOT NULL, 'daily_fund', snap.daily_fund,
      'punches_count', snap.punches_count, 'last_record_hash', snap.last_record_hash, 'result', snap.result) END);
END $$;

-- Zrkadlo month_plan (0024) pre zamestnanca _uid v organizácii _org: plán z verzie z Accessu platnej pre mesiac (pri uzavretom mesiaci pripnutej snímkou);
-- NULL, ak mesiac nepatrí Accessu alebo zamestnanec nemá plán.
CREATE OR REPLACE FUNCTION public.kiosk_month_plan(_org uuid, _uid uuid, _m date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  m date := date_trunc('month', _m)::date;
  vid uuid; snap public.month_closure_snapshots; closed_at timestamptz; sap text; p public.employee_month_plan;
BEGIN
  SELECT c.closed_at INTO closed_at FROM public.month_closures c
   WHERE c.user_id = _uid AND c.year = extract(year FROM m)::int AND c.month = extract(month FROM m)::int;
  IF closed_at IS NOT NULL THEN
    SELECT * INTO snap FROM public.month_closure_snapshots s
     WHERE s.user_id = _uid AND s.year = extract(year FROM m)::int AND s.month = extract(month FROM m)::int AND s.organization_id = _org;
    vid := snap.settings_version_id;
  END IF;
  IF vid IS NULL THEN vid := public.settings_version_for(_org, m); END IF;
  IF vid IS NULL THEN RETURN NULL; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.settings_versions v WHERE v.id = vid AND v.organization_id = _org AND v.origin = 'access') THEN RETURN NULL; END IF;
  SELECT pr.sap_id INTO sap FROM public.profiles pr WHERE pr.id = _uid AND pr.organization_id = _org;
  IF sap IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO p FROM public.employee_month_plan e
   WHERE e.organization_id = _org AND e.version_id = vid AND e.personnel_number = sap AND e.month = m;
  IF NOT FOUND THEN RETURN NULL; END IF;
  RETURN jsonb_build_object(
    'month', to_char(m, 'YYYY-MM'), 'version_id', vid, 'employment_pct', p.employment_pct, 'fund_id', p.fund_id,
    'day_types', to_jsonb(p.day_types), 'expected_min', to_jsonb(p.expected_min), 'regime_ids', to_jsonb(p.regime_ids),
    'window_start_min', p.window_start_min, 'window_end_min', p.window_end_min);
END $$;

-- ===================================================================================================== 2. Môj mesiac na kiosku
-- Vstupy mesačného výpočtu pre zamestnanca identifikovaného kartou (_fp) alebo PIN-ovou vstupenkou (_login_id; presne jedno z nich). _month: ľubovoľný deň mesiaca,
-- NULL = aktuálny mesiac; povolený je aktuálny a predchádzajúci mesiac (kiosk nie je archív). Výsledky: ok (s údajmi), not_valid, bad_month.
-- Čas razenia sa vracia v UTC ako text (rovnako ako kiosk_tap), ostatné hodnoty sú v tvare, ktorý číta aplikácia z tabuliek.
CREATE OR REPLACE FUNCTION public.kiosk_month(_key text, _fp text, _login_id uuid, _month date DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  k public.kiosks; uid uuid;
  now_m date := public.settings_month_now();
  m date; t_from timestamptz; t_to timestamptz;
  fund numeric; punches jsonb; pend_v jsonb; pend_c jsonb;
BEGIN
  k := public.kiosk_by_key(_key);
  uid := public.kiosk_identify(k, _fp, _login_id);
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  m := date_trunc('month', COALESCE(_month, now_m))::date;
  IF m > now_m OR m < (now_m - interval '1 month')::date THEN RETURN jsonb_build_object('result', 'bad_month'); END IF;
  PERFORM public.kiosk_touch(k.id);
  t_from := m::timestamp AT TIME ZONE 'Europe/Bratislava';
  t_to := (m + interval '1 month')::timestamp AT TIME ZONE 'Europe/Bratislava';
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', p.id, 'code', p.code, 'direction', p.direction,
           'client_time', to_char(p.client_time AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
           'drift_minutes', p.drift_minutes, 'source', p.source,
           'voided', p.voided_at IS NOT NULL, 'device_verification', p.device_verification) ORDER BY p.client_time, p.id), '[]'::jsonb)
    INTO punches FROM public.punches p WHERE p.user_id = uid AND p.client_time >= t_from AND p.client_time < t_to;
  SELECT COALESCE(jsonb_agg(r.punch_id ORDER BY r.punch_id), '[]'::jsonb) INTO pend_v
    FROM public.punch_void_requests r JOIN public.punches p ON p.id = r.punch_id
   WHERE r.user_id = uid AND r.status = 'pending' AND p.client_time >= t_from AND p.client_time < t_to;
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'code', c.code, 'direction', c.direction,
           'at_time', to_char(c.at_time AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) ORDER BY c.at_time), '[]'::jsonb)
    INTO pend_c FROM public.corrections c WHERE c.user_id = uid AND c.status = 'pending' AND c.at_time >= t_from AND c.at_time < t_to;
  SELECT q.daily_fund INTO fund FROM public.profiles q WHERE q.id = uid;
  RETURN jsonb_build_object(
    'result', 'ok', 'month', to_char(m, 'YYYY-MM'), 'daily_fund', fund,
    'settings', public.kiosk_month_settings(k.organization_id, uid, m),
    'plan', public.kiosk_month_plan(k.organization_id, uid, m),
    'punches', punches, 'pending_voids', pend_v, 'pending_corrections', pend_c);
END $$;

-- ===================================================================================================== 3. žiadosť o opravu z kiosku
-- _items: pole s jednou alebo dvoma položkami {code, direction, at_time}.
--   * jedna položka = chýbajúce razenie (príchod alebo odchod s kódom),
--   * dve položky = prerušenie „od – do“: prvá je odchod (OUT s kódom prerušenia), druhá návrat (IN), prvá skôr než druhá a v ten istý deň.
-- _reason: dôvod zo zoznamu na kiosku, 3 až 500 znakov. Všetko alebo nič: ak zlyhá ktorákoľvek položka, nevznikne ani prvá.
-- Výsledky: ok, duplicate, not_valid, bad_request, bad_code, bad_time, closed_month, too_many.
CREATE OR REPLACE FUNCTION public.kiosk_correction_request(_key text, _fp text, _login_id uuid, _items jsonb, _reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  k public.kiosks; uid uuid; r text := btrim(COALESCE(_reason, ''));
  n int; i int; it jsonb;
  codes text[] := '{}'; dirs text[] := '{}'; ats timestamptz[] := '{}';
  res text; fail text;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _items IS NULL OR jsonb_typeof(_items) <> 'array' OR jsonb_array_length(_items) NOT BETWEEN 1 AND 2 OR length(r) < 3 OR length(r) > 500 THEN
    RETURN jsonb_build_object('result', 'bad_request');
  END IF;
  n := jsonb_array_length(_items);
  FOR i IN 0 .. n - 1 LOOP
    it := _items -> i;
    IF jsonb_typeof(it) <> 'object' OR jsonb_typeof(it -> 'code') IS DISTINCT FROM 'string' OR jsonb_typeof(it -> 'direction') IS DISTINCT FROM 'string'
       OR jsonb_typeof(it -> 'at_time') IS DISTINCT FROM 'string' OR (it ->> 'direction') NOT IN ('IN', 'OUT') THEN
      RETURN jsonb_build_object('result', 'bad_request');
    END IF;
    codes := codes || (it ->> 'code');
    dirs := dirs || (it ->> 'direction');
    BEGIN
      ats := ats || (it ->> 'at_time')::timestamptz;
    EXCEPTION WHEN others THEN
      RETURN jsonb_build_object('result', 'bad_request');
    END;
  END LOOP;
  IF n = 2 AND NOT (dirs[1] = 'OUT' AND dirs[2] = 'IN') THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  uid := public.kiosk_identify(k, _fp, _login_id);
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  PERFORM public.kiosk_touch(k.id);
  FOR i IN 1 .. n LOOP
    IF NOT EXISTS (SELECT 1 FROM public.absence_codes a WHERE a.code = codes[i]) THEN RETURN jsonb_build_object('result', 'bad_code'); END IF;
    IF ats[i] > now() + interval '10 minutes' OR ats[i] < now() - interval '14 days' THEN RETURN jsonb_build_object('result', 'bad_time'); END IF;
  END LOOP;
  IF n = 2 AND (ats[1] >= ats[2] OR (ats[1] AT TIME ZONE 'Europe/Bratislava')::date <> (ats[2] AT TIME ZONE 'Europe/Bratislava')::date) THEN
    RETURN jsonb_build_object('result', 'bad_time');
  END IF;
  FOR i IN 1 .. n LOOP
    IF public.is_closed(uid, ats[i]) THEN RETURN jsonb_build_object('result', 'closed_month'); END IF;
  END LOOP;
  -- Všetko alebo nič: pri zlyhaní druhej položky sa zruší aj prvá (vnútorný blok s výnimkou vráti zmeny späť).
  BEGIN
    FOR i IN 1 .. n LOOP
      res := public.kiosk_correction_insert(uid, codes[i], dirs[i], ats[i], r);
      IF res <> 'ok' THEN
        fail := res;
        RAISE EXCEPTION 'kiosk_correction_request: vrátenie zmien' USING ERRCODE = 'P0001';
      END IF;
    END LOOP;
  EXCEPTION WHEN raise_exception THEN
    IF fail IS NULL THEN RAISE; END IF;
  END;
  IF fail IS NOT NULL THEN RETURN jsonb_build_object('result', fail); END IF;
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (uid, 'kiosk.correction_requested', k.id::text, jsonb_build_object('via', CASE WHEN _login_id IS NULL THEN 'card' ELSE 'pin' END, 'count', n));
  RETURN jsonb_build_object('result', 'ok');
END $$;

-- ===================================================================================================== 4. žiadosť o zneplatnenie razenia z kiosku
-- Len vlastné razenie zamestnanca, najviac 14 dní staré, nie v uzavretom mesiaci, nie už zneplatnené. Schvaľuje vedúci (decide_punch_void) ako pri žiadosti z aplikácie.
-- Výsledky: ok, duplicate (žiadosť na toto razenie už existuje), not_valid, not_found (aj cudzie razenie), already_voided, closed_month, too_old, bad_request, too_many.
CREATE OR REPLACE FUNCTION public.kiosk_void_request(_key text, _fp text, _login_id uuid, _punch_id bigint, _reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; r text := btrim(COALESCE(_reason, '')); p public.punches; rid uuid;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _punch_id IS NULL OR length(r) < 3 OR length(r) > 500 THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  uid := public.kiosk_identify(k, _fp, _login_id);
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  PERFORM public.kiosk_touch(k.id);
  SELECT * INTO p FROM public.punches x WHERE x.id = _punch_id AND x.user_id = uid;
  IF p.id IS NULL THEN RETURN jsonb_build_object('result', 'not_found'); END IF;
  IF p.voided_at IS NOT NULL THEN RETURN jsonb_build_object('result', 'already_voided'); END IF;
  IF public.is_closed(uid, p.client_time) THEN RETURN jsonb_build_object('result', 'closed_month'); END IF;
  IF p.client_time < now() - interval '14 days' THEN RETURN jsonb_build_object('result', 'too_old'); END IF;
  IF (SELECT count(*) FROM public.punch_void_requests q WHERE q.user_id = uid AND q.status = 'pending') >= 20 THEN RETURN jsonb_build_object('result', 'too_many'); END IF;
  BEGIN
    INSERT INTO public.punch_void_requests (punch_id, user_id, requested_by, reason) VALUES (p.id, uid, uid, r) RETURNING id INTO rid;
  EXCEPTION WHEN unique_violation THEN
    RETURN jsonb_build_object('result', 'duplicate');
  END;
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (uid, 'void_requested', uid::text, jsonb_build_object('request_id', rid, 'punch_id', p.id, 'via', 'kiosk'));
  RETURN jsonb_build_object('result', 'ok');
END $$;

-- ===================================================================================================== 5. práva
-- Funkcie kiosku volá neprihlásený klient (anon) aj prihlásený (rovnako ako kiosk_forgot_request); interné čítanie len serverová rola.
REVOKE ALL ON FUNCTION public.kiosk_month_settings(uuid, uuid, date), public.kiosk_month_plan(uuid, uuid, date),
  public.kiosk_month(text, text, uuid, date), public.kiosk_correction_request(text, text, uuid, jsonb, text),
  public.kiosk_void_request(text, text, uuid, bigint, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_month_settings(uuid, uuid, date), public.kiosk_month_plan(uuid, uuid, date) TO service_role;
GRANT EXECUTE ON FUNCTION public.kiosk_month(text, text, uuid, date), public.kiosk_correction_request(text, text, uuid, jsonb, text),
  public.kiosk_void_request(text, text, uuid, bigint, text) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';

-- Kontrola po spustení (výsledky majú byť true):
--   SELECT has_function_privilege('anon', 'public.kiosk_month(text, text, uuid, date)', 'EXECUTE');
--   SELECT has_function_privilege('anon', 'public.kiosk_month_settings(uuid, uuid, date)', 'EXECUTE') = false;
--   SELECT has_function_privilege('authenticated', 'public.kiosk_month_plan(uuid, uuid, date)', 'EXECUTE') = false;
--   SELECT count(*) = 5 FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('kiosk_month', 'kiosk_month_settings', 'kiosk_month_plan', 'kiosk_correction_request', 'kiosk_void_request');
