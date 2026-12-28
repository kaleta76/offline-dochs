-- Testy po migrácii 0033 (spustenej dvakrát): kódy sú v číselníkoch, nič iné sa nezmenilo, ručné úpravy ostali, razenie s novými kódmi prejde.
\set A2 'a2000000-0000-4000-8000-000000000002'
-- 1. spoločný číselník: LUNCH ostal presne ako bol (ručne doplnený), ERRAND pribudol
SELECT t.ok((SELECT count(*) FROM public.absence_codes) = 9, 'absence_codes má 9 kódov (7 základných, LUNCH, ERRAND)');
SELECT t.ok((SELECT row(sap_code, name, calc_type, counts, limit_days, sort) IS NOT DISTINCT FROM row('0510', 'Obed', 'REAL', false, NULL::numeric, 8) FROM public.absence_codes WHERE code = 'LUNCH'), 'LUNCH v absence_codes: 0510, REAL, nezapočíta sa, sort 8');
SELECT t.ok((SELECT row(sap_code, name, calc_type, counts, limit_days, sort) IS NOT DISTINCT FROM row('ERRAND', 'Služobné vzdialenie', 'REAL_DOPOCET', true, NULL::numeric, 9) FROM public.absence_codes WHERE code = 'ERRAND'), 'ERRAND v absence_codes: zástupný SAP kód, REAL_DOPOCET, započíta sa, sort 9');
-- 2. každá organizácia má oba kódy; ručná úprava v organizácii A ostala, organizácia B dostala východiskové hodnoty
SELECT t.ok((SELECT count(*) FROM public.organizations) = 2 AND (SELECT count(*) FROM public.organization_codes WHERE code IN ('LUNCH', 'ERRAND')) = 4, 'obe organizácie majú LUNCH aj ERRAND (4 riadky)');
SELECT t.ok((SELECT row(sap_code, name) = row('RUCNE', 'Obed (ručne)') FROM public.organization_codes c JOIN public.profiles p ON p.organization_id = c.organization_id WHERE p.id = 'a1000000-0000-4000-8000-000000000001' AND c.code = 'LUNCH'),
            'ručne upravený LUNCH v organizácii A sa neprepísal');
SELECT t.ok((SELECT row(sap_code, name, calc_type, counts, sort) = row('0510', 'Obed', 'REAL', false, 8) FROM public.organization_codes c JOIN public.profiles p ON p.organization_id = c.organization_id WHERE p.id = 'b1000000-0000-4000-8000-000000000001' AND c.code = 'LUNCH'),
            'organizácia B dostala LUNCH s východiskovými hodnotami');
SELECT t.ok((SELECT count(*) FROM public.organization_codes WHERE code = 'ERRAND' AND row(sap_code, name, calc_type, counts, sort) = row('ERRAND', 'Služobné vzdialenie', 'REAL_DOPOCET', true, 9)) = 2, 'obe organizácie majú ERRAND s východiskovými hodnotami');
-- 3. nič iné sa nezmenilo: základných sedem kódov (spoločných aj po organizáciách), funkcie, politiky, stĺpce, spúšťače, počty razení, opráv, auditu a profilov
SELECT t.ok((SELECT v FROM t.stav33 WHERE k = 'abs7') = (SELECT md5(string_agg(a::text, '|' ORDER BY a.code)) FROM public.absence_codes a WHERE a.code NOT IN ('LUNCH', 'ERRAND')), 'základných sedem kódov v absence_codes je nezmenených');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav33 s WHERE s.k LIKE 'org7:%' AND s.v IS DISTINCT FROM
  (SELECT md5(string_agg(c::text, '|' ORDER BY c.code)) FROM public.organization_codes c WHERE c.code NOT IN ('LUNCH', 'ERRAND') AND 'org7:' || c.organization_id = s.k)), 'základných sedem kódov v organization_codes je nezmenených');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav33 s WHERE s.k LIKE 'def:%' AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE 'def:' || p.oid::regprocedure::text = s.k)), 'žiadna funkcia sa nezmenila');
SELECT t.ok((SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind IN ('f', 'p')) = (SELECT count(*) FROM t.stav33 WHERE k LIKE 'def:%'), 'nepribudla ani nezmizla žiadna funkcia');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav33 s WHERE s.k LIKE 'pol:%' AND s.v IS DISTINCT FROM
  (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND 'pol:' || tablename = s.k)), 'žiadna politika sa nezmenila');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav33 s WHERE s.k LIKE 'cols:%' AND s.v IS DISTINCT FROM
  (SELECT string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND 'cols:' || table_name = s.k)), 'žiadny stĺpec sa nezmenil');
SELECT t.ok((SELECT count(*) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace) = (SELECT count(*) FROM t.stav33 WHERE k LIKE 'trg:%'), 'počet spúšťačov sa nezmenil');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav33 s WHERE s.k LIKE 'n:%' AND s.v IS DISTINCT FROM (SELECT x.n::text FROM
  (SELECT 'n:punches' AS k, count(*) AS n FROM public.punches UNION ALL SELECT 'n:corrections', count(*) FROM public.corrections UNION ALL SELECT 'n:audit_log', count(*) FROM public.audit_log UNION ALL SELECT 'n:profiles', count(*) FROM public.profiles) x WHERE x.k = s.k)),
  'počty razení, opráv, auditu a profilov sa nezmenili');
-- 4. razenie s novými kódmi teraz prejde (v pokusnej vnorenej transakcii, nič sa nezapíše)
DO $$
BEGIN
  BEGIN
    INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES
      ('c0000000-0000-4000-8000-000000000002', 'a2000000-0000-4000-8000-000000000002', 'ERRAND', 'OUT', now() - interval '2 hours', 'terminal'),
      ('c0000000-0000-4000-8000-000000000003', 'a2000000-0000-4000-8000-000000000002', 'LUNCH',  'OUT', now() - interval '1 hour',  'terminal');
    PERFORM t.ok((SELECT count(*) FROM public.punches WHERE code IN ('ERRAND', 'LUNCH')) = 2, 'razenia s kódmi ERRAND a LUNCH sa uložili');
    RAISE EXCEPTION 'SPAT_POKUS';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'SPAT_POKUS' THEN RAISE; END IF;
  END;
END $$;
SELECT t.ok((SELECT count(*) FROM public.punches WHERE code IN ('ERRAND', 'LUNCH')) = 0, 'pokusné razenia sa vrátili späť');
-- 5. nová organizácia po migrácii dostane všetkých 9 kódov kopírovaním z absence_codes (v pokusnej vnorenej transakcii)
DO $$
BEGIN
  BEGIN
    INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES ('c1000000-0000-4000-8000-000000000001', 'c1@test', '{"organization_name":"ORG C","sap_id":"9000001"}');
    PERFORM t.ok((SELECT count(*) FROM public.organization_codes c JOIN public.profiles p ON p.organization_id = c.organization_id WHERE p.id = 'c1000000-0000-4000-8000-000000000001') = 9
                 AND (SELECT count(*) FROM public.organization_codes c JOIN public.profiles p ON p.organization_id = c.organization_id WHERE p.id = 'c1000000-0000-4000-8000-000000000001' AND c.code IN ('LUNCH', 'ERRAND')) = 2,
                 'nová organizácia dostane 9 kódov vrátane LUNCH a ERRAND');
    RAISE EXCEPTION 'SPAT_POKUS';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'SPAT_POKUS' THEN RAISE; END IF;
  END;
END $$;
SELECT t.ok((SELECT count(*) FROM public.organizations) = 2, 'pokusná organizácia sa vrátila späť');
SELECT 'HOTOVO: testy 0033 prešli' AS vysledok;
