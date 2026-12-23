-- Testy migrácie 0034 (kódy z Accessu sa zakladajú pri prijatí konfigurácie). Spúšťa sa cez tools/sql_test/0034.sh po 0034 (dvakrát). Údaje sú vymyslené.

-- 0. migrácia nasadená: spúšťač je zapnutý, funkcia je SECURITY DEFINER s prázdnou cestou hľadania a klient ju nesmie volať
SELECT t.ok((SELECT count(*) FROM pg_trigger g WHERE g.tgrelid = 'public.settings_versions'::regclass AND g.tgname = 'settings_versions_access_codes' AND g.tgenabled = 'O') = 1,
            '0034: spúšťač settings_versions_access_codes je jeden a zapnutý');
SELECT t.ok((SELECT pg_get_triggerdef(g.oid) FROM pg_trigger g WHERE g.tgname = 'settings_versions_access_codes') LIKE 'CREATE TRIGGER settings_versions_access_codes AFTER INSERT ON public.settings_versions%'
        AND (SELECT pg_get_triggerdef(g.oid) FROM pg_trigger g WHERE g.tgname = 'settings_versions_access_codes') LIKE '%origin = ''access''%', '0034: spúšťač je AFTER INSERT len pre origin = access');
SELECT t.ok((SELECT p.prosecdef AND 'search_path=""' = ANY (p.proconfig) FROM pg_proc p WHERE p.proname = 'settings_versions_access_codes'), '0034: funkcia je SECURITY DEFINER s prázdnou cestou hľadania');
SELECT t.ok(NOT has_function_privilege('authenticated', 'public.settings_versions_access_codes()', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.settings_versions_access_codes()', 'EXECUTE'),
            '0034: funkciu spúšťača klient nesmie volať');

-- 1. verzia z terminálu (origin terminal) kódy nezakladá
SELECT t.vers('A', NULL, jsonb_build_object('terminal_code_map', jsonb_build_array(jsonb_build_object('code', 'TERMKOD', 'interruption', 5))), 'terminal');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.absence_codes WHERE code = 'TERMKOD') AND NOT EXISTS (SELECT 1 FROM public.organization_codes WHERE code = 'TERMKOD'), 'terminálová verzia kód nezaložila');

-- 2. verzia z Accessu pre organizáciu A: nový kód SKOLENIE (dvakrát v mape), existujúce WORK, LUNCH, ERRAND, neplatné kódy
CREATE TABLE t.pred2 AS SELECT
  (SELECT count(*) FROM public.absence_codes) AS n_abs, (SELECT COALESCE(max(sort), 0) FROM public.absence_codes) AS max_sort,
  (SELECT md5(string_agg(c::text, '|' ORDER BY c.code)) FROM public.organization_codes c WHERE c.organization_id = (SELECT id FROM t.org WHERE k = 'A') AND c.code IN ('WORK', 'LUNCH', 'ERRAND')) AS fp_a,
  (SELECT count(*) FROM public.audit_log WHERE action = 'codes.created_from_access') AS n_audit;
SELECT t.vers('A', '2026.12.23.1800', jsonb_build_object(
  'terminal_code_map', jsonb_build_array(
    jsonb_build_object('code', 'SKOLENIE', 'interruption', 12), jsonb_build_object('code', 'WORK', 'interruption', 1), jsonb_build_object('code', 'LUNCH', 'interruption', 3),
    jsonb_build_object('code', 'ERRAND'), jsonb_build_object('code', 'bad code', 'interruption', 4), jsonb_build_object('code', 'lower', 'interruption', 4),
    jsonb_build_object('code', 'A' || repeat('B', 20), 'interruption', 4), jsonb_build_object('code', 'SKOLENIE', 'interruption', 99)),
  'interruptions', jsonb_build_array(
    jsonb_build_object('code', 12, 'name', 'Školenie' || chr(10) || 'kurz', 'calc', 'COUNTED'), jsonb_build_object('code', 1, 'name', 'Práca z Accessu', 'calc', 'WORK'),
    jsonb_build_object('code', 3, 'name', 'Obed z Accessu', 'calc', 'LUNCH'), jsonb_build_object('code', 99, 'name', 'Druhé prerušenie', 'calc', 'UNPAID'))));
SELECT t.ok((SELECT count(*) FROM public.absence_codes) = (SELECT n_abs FROM t.pred2) + 1, 'A: v spoločnom číselníku pribudol presne jeden kód');
SELECT t.ok((SELECT row(sap_code, name, calc_type, counts, limit_days, sort) IS NOT DISTINCT FROM row('SKOLENIE', 'SKOLENIE', 'REAL', false, NULL::numeric, (SELECT max_sort + 1 FROM t.pred2))
               FROM public.absence_codes WHERE code = 'SKOLENIE'), 'A: spoločný riadok SKOLENIE je len identifikátor (sap_code = name = kód, REAL, nezapočíta sa)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.absence_codes WHERE code IN ('bad code', 'lower') OR code LIKE 'AB%' OR name LIKE '%kurz%'), 'A: neplatné kódy sa nezaložili a názov z Accessu nie je v spoločnom číselníku');
SELECT t.ok((SELECT row(sap_code, name, calc_type, counts) IS NOT DISTINCT FROM row('SKOLENIE', 'Školenie kurz', 'REAL_DOPOCET', true) FROM public.organization_codes
              WHERE organization_id = (SELECT id FROM t.org WHERE k = 'A') AND code = 'SKOLENIE'), 'A: riadok organizácie má názov z jej verzie (riadiaci znak nahradený medzerou), COUNTED = započítava sa, SAP kód = kód');
SELECT t.ok((SELECT md5(string_agg(c::text, '|' ORDER BY c.code)) FROM public.organization_codes c WHERE c.organization_id = (SELECT id FROM t.org WHERE k = 'A') AND c.code IN ('WORK', 'LUNCH', 'ERRAND')) = (SELECT fp_a FROM t.pred2),
            'A: existujúce riadky WORK (ručne upravený), LUNCH a ERRAND sa neprepísali');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.organization_codes WHERE code = 'SKOLENIE' AND organization_id IN (SELECT id FROM t.org WHERE k IN ('B', 'C'))), 'A: iné organizácie kód nedostali');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'codes.created_from_access') = (SELECT n_audit FROM t.pred2) + 1, 'A: vznikol presne jeden záznam v audite');
SELECT t.ok((SELECT details = jsonb_build_object('config_version', '2026.12.23.1800', 'common', jsonb_build_array('SKOLENIE'), 'organization', jsonb_build_array('SKOLENIE')) AND target = (SELECT id::text FROM t.org WHERE k = 'A')
                    AND actor = 'a1000000-0000-4000-8000-000000000001' AND details::text NOT LIKE '%kurz%'
               FROM public.audit_log WHERE action = 'codes.created_from_access' ORDER BY id DESC LIMIT 1), 'A: audit obsahuje len identifikátory kódov a verziu, nie názvy');
-- razenie s novým kódom už server prijme (cudzí kľúč je splnený)
DO $$
BEGIN
  BEGIN
    INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES
      ('c0000000-0000-4000-8000-000000000011', 'a2000000-0000-4000-8000-000000000002', 'SKOLENIE', 'OUT', now() - interval '1 hour', 'terminal');
    PERFORM t.ok((SELECT count(*) FROM public.punches WHERE code = 'SKOLENIE') = 1, 'razenie s kódom SKOLENIE sa uložilo');
    RAISE EXCEPTION 'SPAT_POKUS';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'SPAT_POKUS' THEN RAISE; END IF;
  END;
END $$;

-- 3. organizácia C (nemá ERRAND; ten je v spoločnom číselníku): dostane riadky s názvami z VLASTNEJ verzie, spoločné riadky sa nemenia
CREATE TABLE t.pred3 AS SELECT (SELECT count(*) FROM public.absence_codes) AS n_abs, (SELECT md5(string_agg(a::text, '|' ORDER BY a.code)) FROM public.absence_codes a) AS fp_abs,
  (SELECT count(*) FROM public.audit_log WHERE action = 'codes.created_from_access') AS n_audit;
SELECT t.vers('C', '2026.12.23.1810', jsonb_build_object(
  'terminal_code_map', jsonb_build_array(jsonb_build_object('code', 'ERRAND', 'interruption', 7), jsonb_build_object('code', 'SKOLENIE', 'interruption', 12)),
  'interruptions', jsonb_build_array(jsonb_build_object('code', 7, 'name', 'Služobné vzdialenie C', 'calc', 'COUNTED'), jsonb_build_object('code', 12, 'name', 'Školenie C', 'calc', 'UNPAID'))));
SELECT t.ok((SELECT fp_abs FROM t.pred3) = (SELECT md5(string_agg(a::text, '|' ORDER BY a.code)) FROM public.absence_codes a), 'C: spoločný číselník sa nezmenil');
SELECT t.ok((SELECT row(sap_code, name, calc_type, counts) IS NOT DISTINCT FROM row('ERRAND', 'Služobné vzdialenie C', 'REAL_DOPOCET', true) FROM public.organization_codes
              WHERE organization_id = (SELECT id FROM t.org WHERE k = 'C') AND code = 'ERRAND'), 'C: ERRAND má SAP kód zo spoločného číselníka a názov z verzie organizácie C');
SELECT t.ok((SELECT row(sap_code, name, calc_type, counts) IS NOT DISTINCT FROM row('SKOLENIE', 'Školenie C', 'REAL', false) FROM public.organization_codes
              WHERE organization_id = (SELECT id FROM t.org WHERE k = 'C') AND code = 'SKOLENIE'), 'C: SKOLENIE má názov a výpočet z verzie organizácie C (UNPAID sa nezapočíta)');
SELECT t.ok((SELECT name FROM public.organization_codes WHERE organization_id = (SELECT id FROM t.org WHERE k = 'A') AND code = 'SKOLENIE') = 'Školenie kurz', 'C: riadok organizácie A sa neprepísal');
SELECT t.ok((SELECT details = jsonb_build_object('config_version', '2026.12.23.1810', 'common', '[]'::jsonb, 'organization', jsonb_build_array('ERRAND', 'SKOLENIE'))
               FROM public.audit_log WHERE action = 'codes.created_from_access' ORDER BY id DESC LIMIT 1), 'C: audit uvádza len kódy založené pre organizáciu, nič nové v spoločnom číselníku');

-- 4. opakovanie: tá istá mapa v novej verzii nič nezaloží a nezapíše do auditu
CREATE TABLE t.pred4 AS SELECT (SELECT count(*) FROM public.absence_codes) AS n_abs, (SELECT count(*) FROM public.organization_codes) AS n_org, (SELECT count(*) FROM public.audit_log) AS n_audit;
SELECT t.vers('A', '2026.12.23.1900', (SELECT config FROM public.settings_versions WHERE config_version = '2026.12.23.1800'));
SELECT t.ok((SELECT n_abs FROM t.pred4) = (SELECT count(*) FROM public.absence_codes) AND (SELECT n_org FROM t.pred4) = (SELECT count(*) FROM public.organization_codes)
        AND (SELECT n_audit FROM t.pred4) = (SELECT count(*) FROM public.audit_log), '4: opakovaná mapa nič nezaložila ani nezapísala do auditu');

-- 5. nepravidelné tvary konfigurácie nesmú zhodiť prijatie konfigurácie (ostatné verzie sa uložia)
SELECT t.vers('B', '2026.12.23.2001', '{}'::jsonb);
SELECT t.vers('B', '2026.12.23.2002', jsonb_build_object('terminal_code_map', 'text'));
SELECT t.vers('B', '2026.12.23.2003', jsonb_build_object('terminal_code_map', jsonb_build_object('code', 'OBJ_NIE_POLE')));
SELECT t.vers('B', '2026.12.23.2004', jsonb_build_object('terminal_code_map', jsonb_build_array(1, 's', NULL, jsonb_build_object('code', 5), jsonb_build_object('code', NULL), jsonb_build_object('code', 'OK1', 'interruption', '12'),
  jsonb_build_object('code', 'OK2', 'interruption', 99999)), 'interruptions', 'zle'));
SELECT t.vers('B', '2026.12.23.2005', jsonb_build_object('terminal_code_map', jsonb_build_array(jsonb_build_object('code', 'OK3', 'interruption', 7)), 'interruptions', jsonb_build_array(1, NULL, jsonb_build_object('code', 7, 'name', NULL))));
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.absence_codes WHERE code = 'OBJ_NIE_POLE'), '5: mapa, ktorá nie je pole, sa ignoruje');
SELECT t.ok((SELECT count(*) FROM public.absence_codes WHERE code IN ('OK1', 'OK2', 'OK3')) = 3 AND (SELECT count(*) FROM public.organization_codes WHERE organization_id = (SELECT id FROM t.org WHERE k = 'B') AND code IN ('OK1', 'OK2', 'OK3')) = 3,
            '5: platné kódy z pokazenej konfigurácie sa založili aj v organizácii B');
SELECT t.ok((SELECT bool_and(name = code) FROM public.organization_codes WHERE organization_id = (SELECT id FROM t.org WHERE k = 'B') AND code IN ('OK1', 'OK2', 'OK3')), '5: bez použiteľného prerušenia je názov rovný kódu');
SELECT t.ok((SELECT count(*) FROM public.settings_versions WHERE organization_id = (SELECT id FROM t.org WHERE k = 'B') AND origin = 'access') = 5, '5: všetky pokazené verzie sa uložili');

-- 6. strop 300 kódov v spoločnom číselníku: pri prekročení sa zlyhá a verzia sa neuloží; kódy už v číselníku fungujú aj na strope (všetko v pokusnej transakcii)
DO $$
DECLARE n_verzii int;
BEGIN
  BEGIN
    INSERT INTO public.absence_codes (code, sap_code, name, calc_type) SELECT 'FILL_' || g, 'x', 'x', 'REAL' FROM generate_series(1, 299 - (SELECT count(*) FROM public.absence_codes)) g;
    PERFORM t.ok((SELECT count(*) FROM public.absence_codes) = 299, 'strop: číselník doplnený na 299 kódov');
    SELECT count(*) INTO n_verzii FROM public.settings_versions;
    PERFORM t.must_fail($q$SELECT t.vers('B', '2026.12.23.2100', jsonb_build_object('terminal_code_map', jsonb_build_array(jsonb_build_object('code', 'NOVY1'), jsonb_build_object('code', 'NOVY2'))))$q$, '%má už 300 kódov%');
    PERFORM t.ok((SELECT count(*) FROM public.settings_versions) = n_verzii AND NOT EXISTS (SELECT 1 FROM public.absence_codes WHERE code IN ('NOVY1', 'NOVY2')), 'strop: pri prekročení sa verzia ani kódy neuložili');
    PERFORM t.vers('B', '2026.12.23.2101', jsonb_build_object('terminal_code_map', jsonb_build_array(jsonb_build_object('code', 'NOVY3'))));
    PERFORM t.ok((SELECT count(*) FROM public.absence_codes) = 300, 'strop: tristý kód sa ešte založil');
    PERFORM t.vers('B', '2026.12.23.2102', jsonb_build_object('terminal_code_map', jsonb_build_array(jsonb_build_object('code', 'OK1'), jsonb_build_object('code', 'NOVY3'))));
    PERFORM t.ok((SELECT count(*) FROM public.absence_codes) = 300, 'strop: už existujúce kódy sa na strope spracujú bez chyby');
    RAISE EXCEPTION 'SPAT_POKUS';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'SPAT_POKUS' THEN RAISE; END IF;
  END;
END $$;
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.absence_codes WHERE code LIKE 'FILL\_%' OR code LIKE 'NOVY%'), 'strop: pokusné kódy sa vrátili späť');

-- 7. nemennosť verzií ostala: úprava aj zmazanie zlyhajú
SELECT t.must_fail($q$UPDATE public.settings_versions SET reason = 'edit'$q$, '%Verzia nastavení sa nedá zmeniť ani zmazať%');
SELECT t.must_fail($q$DELETE FROM public.settings_versions$q$, '%Verzia nastavení sa nedá zmeniť ani zmazať%');

-- 8. nič iné sa nezmenilo: funkcie (okrem našej), politiky, stĺpce, spúšťače (okrem nášho), počty
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav34 s WHERE s.k LIKE 'def:%' AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE 'def:' || p.oid::regprocedure::text = s.k)), '8: definície pôvodných funkcií sa nezmenili');
SELECT t.ok((SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind IN ('f', 'p')) = (SELECT count(*) FROM t.stav34 WHERE k LIKE 'def:%') + 1
        AND EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'settings_versions_access_codes'), '8: pribudla jediná funkcia, settings_versions_access_codes');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav34 s WHERE s.k LIKE 'pol:%' AND s.v IS DISTINCT FROM (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
  FROM pg_policies WHERE schemaname = 'public' AND 'pol:' || tablename = s.k)), '8: politiky sa nezmenili');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav34 s WHERE s.k LIKE 'cols:%' AND s.v IS DISTINCT FROM (SELECT string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position)
  FROM information_schema.columns WHERE table_schema = 'public' AND 'cols:' || table_name = s.k)), '8: stĺpce tabuliek sa nezmenili');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav34 s WHERE s.k LIKE 'trg:%' AND s.v IS DISTINCT FROM (SELECT pg_get_triggerdef(g.oid) FROM pg_trigger g WHERE 'trg:' || g.tgname || ':' || g.tgrelid::regclass = s.k)), '8: pôvodné spúšťače sa nezmenili');
SELECT t.ok((SELECT count(*) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace) = (SELECT count(*) FROM t.stav34 WHERE k LIKE 'trg:%') + 1, '8: pribudol jediný spúšťač');
SELECT t.ok((SELECT v FROM t.stav34 WHERE k = 'abs') = (SELECT md5(string_agg(a::text, '|' ORDER BY a.code)) FROM public.absence_codes a JOIN t.abs_pred p ON p.code = a.code), '8: pôvodné riadky spoločného číselníka sa nezmenili');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav34 s WHERE s.k LIKE 'org:%' AND s.v IS DISTINCT FROM (SELECT md5(string_agg(c::text, '|' ORDER BY c.code)) FROM public.organization_codes c
  JOIN t.kody_pred p ON p.organization_id = c.organization_id AND p.code = c.code WHERE 'org:' || c.organization_id = s.k)), '8: pôvodné riadky číselníkov všetkých organizácií sa nezmenili');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav34 s WHERE s.k IN ('n:corrections', 'n:profiles', 'n:audit_inych') AND s.v IS DISTINCT FROM (SELECT x.n::text FROM
  (SELECT 'n:corrections' AS k, count(*) AS n FROM public.corrections UNION ALL SELECT 'n:profiles', count(*) FROM public.profiles
   UNION ALL SELECT 'n:audit_inych', count(*) FROM public.audit_log WHERE action <> 'codes.created_from_access') x WHERE x.k = s.k)), '8: počty opráv, profilov a ostatného auditu sa nezmenili');
SELECT 'HOTOVO: testy 0034 prešli' AS vysledok;
