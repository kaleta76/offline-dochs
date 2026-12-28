-- Testy migrácie 0035 (kiosk berie tlačidlá z konfigurácie z Accessu). Spúšťa sa cez tools/sql_test/0035.sh po 0035 (nasadenej dvakrát). Údaje sú vymyslené.
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set K4 '5555555555555555555555555555555555555555555555555555555555555555'
\set KB '3333333333333333333333333333333333333333333333333333333333333333'

CREATE FUNCTION t.kcfg(k text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_terminal_config(k); END $$;
CREATE FUNCTION t.vers35(_org text, _ord int, _origin text, _valid date, _ver text, _cfg jsonb) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid;
BEGIN
  INSERT INTO public.settings_versions (organization_id, ord, origin, valid_from, reason, config, config_version, created_by)
  VALUES ((SELECT id FROM t.org WHERE k = _org), _ord, _origin, _valid, CASE WHEN _origin = 'access' THEN 'import' ELSE 'edit' END, _cfg,
          CASE WHEN _origin = 'access' THEN _ver END, CASE WHEN _origin = 'access' THEN 'a1000000-0000-4000-8000-000000000001'::uuid END)
  RETURNING id INTO v;
  RETURN v;
END $$;
SELECT date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava')::date AS mesiac \gset
SELECT (:'mesiac'::date + interval '1 month')::date AS dalsi \gset
SELECT (:'mesiac'::date - interval '6 months')::date AS davno \gset

-- 1. funkcia a práva
SELECT t.ok(EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = 'public.kiosk_terminal_config(text)'::regprocedure AND p.prosecdef AND 'search_path=""' = ANY (p.proconfig)),
            'funkcia je SECURITY DEFINER s prázdnym search_path');
SELECT t.ok(has_function_privilege('anon', 'public.kiosk_terminal_config(text)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_terminal_config(text)', 'EXECUTE'),
            'anon a authenticated funkciu smú spustiť (ako kiosk_sync)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                         WHERE p.oid = 'public.kiosk_terminal_config(text)'::regprocedure AND a.grantee = 0), 'PUBLIC funkciu spustiť nesmie');
SELECT t.ok((SELECT proacl::text FROM pg_proc WHERE oid = 'public.kiosk_terminal_config(text)'::regprocedure) = (SELECT proacl::text FROM pg_proc WHERE oid = 'public.kiosk_sync(text)'::regprocedure),
            'práva sú rovnaké ako pri kiosk_sync');

-- 2. kľúč zariadenia: neznámy, zlý tvar, NULL a zrušený kiosk dostanú rovnakú chybu a nič sa nevráti
SELECT t.ok(t.err('SELECT t.kcfg(' || quote_literal(repeat('f', 64)) || ')') LIKE '28000 Zariadenie nie je schválené%', 'neznámy kľúč: chyba 28000');
SELECT t.ok(t.err('SELECT t.kcfg(''kratky'')') = t.err('SELECT t.kcfg(' || quote_literal(repeat('f', 64)) || ')'), 'zlý tvar kľúča dá rovnakú odpoveď ako neznámy kľúč');
SELECT t.ok(t.err('SELECT t.kcfg(NULL)') = t.err('SELECT t.kcfg(' || quote_literal(repeat('f', 64)) || ')'), 'NULL kľúč dá rovnakú odpoveď ako neznámy kľúč');
SELECT t.ok(t.err(format('SELECT t.kcfg(%L)', :'K4')) = t.err('SELECT t.kcfg(' || quote_literal(repeat('f', 64)) || ')'), 'zrušený kiosk dostane rovnakú chybu ako neznámy');

-- 3. bez verzie nastavení: pevné menu (null)
SELECT t.kcfg(:'KB') AS r_bez \gset
SELECT t.ok(:'r_bez'::jsonb = '{"config_version": null, "ord": null, "doc": null}'::jsonb, 'organizácia bez verzie nastavení: odpoveď s null doc (' || :'r_bez' || ')');

-- 4. organizácia A: stará terminálová verzia, potom verzia z Accessu platná od aktuálneho mesiaca. Obsah má aj kľúče, ktoré sa na kiosk dostať nesmú.
SELECT t.vers35('A', 1, 'terminal', :'davno', NULL, jsonb_build_object('interruptions', jsonb_build_array(jsonb_build_object('code', 1, 'name', 'Pracovná doba')),
                                                                    'terminal_code_map', jsonb_build_array(jsonb_build_object('code', 'WORK', 'interruption', 1)))) IS NOT NULL AS ok1 \gset
SELECT t.kcfg(:'K1') AS r1 \gset
SELECT t.ok((:'r1'::jsonb ->> 'ord') = '1' AND jsonb_array_length(:'r1'::jsonb #> '{doc,interruptions}') = 1 AND (:'r1'::jsonb ->> 'config_version') = '',
            'stará terminálová verzia sa vráti s ord 1 a prázdnou verziou konfigurácie (' || :'r1' || ')');

SELECT t.vers35('A', 2, 'access', :'mesiac', '2026.12.23.1915', jsonb_build_object(
  'config_version', '2026.12.23.1915',
  'rules', jsonb_build_object('correction_deadline_day', 5, 'work_window_start_min', 360, 'tajne_pravidlo', 'NEPUSTAT'),
  'employees', jsonb_build_array(jsonb_build_object('sap_id', '9000001', 'name', 'NEPUSTAT')),
  'holidays', jsonb_build_array('2026-12-25'),
  'interruptions', jsonb_build_array(
    jsonb_build_object('code', 1, 'name', 'Pracovná doba'),
    jsonb_build_object('code', 2, 'name', 'Návšteva lekára', 'terminal_button', true, 'terminal_label', 'Lekár', 'terminal_order', 1, 'terminal_icon', 'doctor', 'needs_approval', false, 'calc', 'COUNTED', 'secret', 'NEPUSTAT'),
    jsonb_build_object('code', 23, 'name', 'Školenie', 'terminal_button', true, 'terminal_label', 'Školenie', 'terminal_order', 2, 'terminal_request', true, 'full_day_only', false),
    'nie-objekt', 42,
    jsonb_build_object('code', 8, 'name', 'Dovolenka', 'full_day_only', true)),
  'terminal_code_map', jsonb_build_array(
    jsonb_build_object('code', 'WORK', 'interruption', 1), jsonb_build_object('code', 'DOCTOR', 'interruption', 2),
    jsonb_build_object('code', 'SKOLENIE', 'interruption', 23, 'plan', 'NEPUSTAT'), 'nie-objekt'))) IS NOT NULL AS ok2 \gset
SELECT t.kcfg(:'K1') AS r2 \gset
SELECT t.ok((:'r2'::jsonb ->> 'ord') = '2' AND (:'r2'::jsonb ->> 'config_version') = '2026.12.23.1915', 'platná je verzia 2 z Accessu (' || (:'r2'::jsonb ->> 'ord') || ')');
SELECT t.ok(jsonb_array_length(:'r2'::jsonb #> '{doc,interruptions}') = 4 AND jsonb_array_length(:'r2'::jsonb #> '{doc,terminal_code_map}') = 3, 'prvky, ktoré nie sú objekt, sa vynechajú (4 prerušenia, 3 riadky mapy)');
SELECT t.ok(:'r2' NOT LIKE '%NEPUSTAT%' AND :'r2' NOT LIKE '%9000001%' AND :'r2' NOT LIKE '%employees%' AND :'r2' NOT LIKE '%holidays%' AND :'r2' NOT LIKE '%work_window%' AND :'r2' NOT LIKE '%COUNTED%',
            'na kiosk sa nedostane nič mimo pevných kľúčov (zamestnanci, sviatky, výpočtové pravidlá, interné polia)');
SELECT t.ok((:'r2'::jsonb #>> '{doc,rules,correction_deadline_day}') = '5', 'z pravidiel ide len lehota na opravu');
SELECT t.ok((:'r2'::jsonb #> '{doc,interruptions,1}') = '{"code": 2, "name": "Návšteva lekára", "terminal_button": true, "terminal_label": "Lekár", "terminal_order": 1, "terminal_icon": "doctor", "needs_approval": false}'::jsonb,
            'prerušenie s tlačidlom nesie len pevné kľúče');
SELECT t.ok((:'r2'::jsonb #> '{doc,terminal_code_map,2}') = '{"code": "SKOLENIE", "interruption": 23}'::jsonb, 'riadok mapy nesie len code a interruption');
SELECT t.ok(ARRAY(SELECT e ->> 'code' FROM jsonb_array_elements(:'r2'::jsonb #> '{doc,interruptions}') e) = ARRAY['1', '2', '23', '8'], 'poradie prerušení sa zachová');

-- 5. verzie, ktoré ešte neplatia alebo nie sú na časovej osi, sa nevyberú
SELECT t.vers35('A', 3, 'access', :'dalsi', '2027.01.02.0900', jsonb_build_object('interruptions', jsonb_build_array(jsonb_build_object('code', 99, 'name', 'BUDUCE')), 'terminal_code_map', '[]'::jsonb)) IS NOT NULL AS ok3 \gset
SELECT t.vers35('A', 4, 'access', NULL, '2026.12.30.1200', jsonb_build_object('interruptions', jsonb_build_array(jsonb_build_object('code', 98, 'name', 'BEZ_PLATNOSTI')), 'terminal_code_map', '[]'::jsonb)) IS NOT NULL AS ok4 \gset
SELECT t.kcfg(:'K1') AS r3 \gset
SELECT t.ok((:'r3'::jsonb ->> 'ord') = '2' AND :'r3' NOT LIKE '%BUDUCE%' AND :'r3' NOT LIKE '%BEZ_PLATNOSTI%', 'verzia platná až od budúceho mesiaca a verzia bez platnosti sa nevyberú');
SELECT t.ok((:'r3'::jsonb) = (:'r2'::jsonb), 'odpoveď sa nezmenila');

-- 6. organizácie sa nemiešajú: kiosk organizácie B nedostane verzie organizácie A
SELECT t.kcfg(:'KB') AS rb \gset
SELECT t.ok(:'rb'::jsonb = '{"config_version": null, "ord": null, "doc": null}'::jsonb, 'kiosk organizácie B nedostane konfiguráciu organizácie A');
SELECT t.vers35('B', 1, 'terminal', :'davno', NULL, jsonb_build_object('interruptions', jsonb_build_array(jsonb_build_object('code', 5, 'name', 'Len B')), 'terminal_code_map', '[]'::jsonb)) IS NOT NULL AS okb \gset
SELECT t.kcfg(:'KB') AS rb2 \gset
SELECT t.ok(:'rb2' LIKE '%Len B%' AND :'rb2' NOT LIKE '%Školenie%' AND (:'rb2'::jsonb ->> 'ord') = '1', 'kiosk organizácie B dostane len svoju verziu');
SELECT t.kcfg(:'K1') AS r4 \gset
SELECT t.ok(:'r4' NOT LIKE '%Len B%', 'kiosk organizácie A nedostane verziu organizácie B');

-- 7. neobvyklý obsah: prerušenia nie sú pole, strop 100 prerušení a 200 riadkov mapy
SELECT t.vers35('B', 2, 'terminal', :'mesiac', NULL, jsonb_build_object('interruptions', 'nie-pole', 'terminal_code_map', jsonb_build_object('a', 1))) IS NOT NULL AS okb2 \gset
SELECT t.kcfg(:'KB') AS rb3 \gset
SELECT t.ok((:'rb3'::jsonb #> '{doc,interruptions}') = '[]'::jsonb AND (:'rb3'::jsonb #> '{doc,terminal_code_map}') = '[]'::jsonb AND (:'rb3'::jsonb #> '{doc,rules}') = '{}'::jsonb,
            'prerušenia a mapa, ktoré nie sú pole, dajú prázdne polia a prázdne pravidlá (' || :'rb3' || ')');
SELECT t.vers35('B', 3, 'terminal', :'mesiac', NULL, jsonb_build_object(
  'interruptions', (SELECT jsonb_agg(jsonb_build_object('code', g, 'name', 'P' || g)) FROM generate_series(1, 150) g),
  'terminal_code_map', (SELECT jsonb_agg(jsonb_build_object('code', 'K' || g, 'interruption', g)) FROM generate_series(1, 250) g))) IS NOT NULL AS okb3 \gset
SELECT t.kcfg(:'KB') AS rb4 \gset
SELECT t.ok(jsonb_array_length(:'rb4'::jsonb #> '{doc,interruptions}') = 100 AND jsonb_array_length(:'rb4'::jsonb #> '{doc,terminal_code_map}') = 200
        AND (:'rb4'::jsonb #>> '{doc,interruptions,0,code}') = '1' AND (:'rb4'::jsonb #>> '{doc,interruptions,99,code}') = '100', 'strop 100 prerušení a 200 riadkov mapy, od začiatku');

-- 8. funkcia nič nezapisuje: audit_log a tabuľky ostali
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action LIKE '%terminal_config%' OR action LIKE '%kiosk_config%'), 'do audit_log sa nezapisuje');

-- 9. nič iné sa nezmenilo (odtlačky z prípravy)
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav35 s WHERE s.k LIKE 'def:%' AND s.v <> (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND 'def:' || p.proname = s.k)),
            'definície kiosk_sync, kiosk_punch a ostatných funkcií sú nezmenené');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav35 s WHERE s.k LIKE 'acl:%' AND s.v <> (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND 'acl:' || p.proname = s.k)), 'práva existujúcich funkcií sú nezmenené');
SELECT t.ok((SELECT string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public') = (SELECT v FROM t.stav35 WHERE k = 'tables'), 'žiadna nová tabuľka');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav35 s WHERE s.k LIKE 'cols:%' AND s.v <> (SELECT string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND 'cols:' || table_name = s.k)), 'stĺpce tabuliek sú nezmenené');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav35 s WHERE s.k LIKE 'pol:%' AND s.v <> (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND 'pol:' || tablename = s.k)), 'politiky sú nezmenené');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav35 s WHERE s.k LIKE 'trg:%' AND s.v <> (SELECT pg_get_triggerdef(g.oid) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace AND 'trg:' || g.tgname || ':' || g.tgrelid::regclass = s.k)), 'spúšťače sú nezmenené');
SELECT t.ok((SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s) = (SELECT v FROM t.stav35 WHERE k = 'spec'), 'zoznam tabuliek prenosu organizácie je nezmenený');
