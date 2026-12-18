-- Bez migrácie 0032, s prevzatím ručne založeného účtu (prevziat=1).
SELECT id AS org FROM public.organizations WHERE name = 'SKUS TEST' \gset
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deputy_id'), 'bez 0032: stĺpec zástupcu neexistuje');
SELECT t.ok((SELECT count(*) FROM public.profiles WHERE organization_id = :'org' AND sap_id ~ '^90000(1[1-5]|2[1-3]|31)$') = 9, 'bez 0032: 9 účtov zo zoznamu (jeden prevzatý, osem nových)');
SELECT t.ok((SELECT count(*) FROM auth.users WHERE raw_app_meta_data ->> 'skusobna_struktura' = '1' AND id IN (SELECT id FROM public.profiles WHERE organization_id = :'org')) = 8, 'bez 0032: osem účtov nesie značku skriptu, prevzatý nie');
SELECT t.ok((SELECT v FROM t.skus_stav WHERE k = 'cudzi') = (SELECT md5(to_jsonb(u)::text) FROM auth.users u WHERE u.id = 'd3000000-0000-4000-8000-000000000013'), 'bez 0032: prevzatý účet (heslo, značky) ostal nezmenený');
SELECT t.ok(t.mgr('9000013') = '9000011' AND (SELECT department FROM public.profiles WHERE id = t.p('9000013')) = 'Budova A', 'bez 0032: prevzatému účtu sa nastavil vedúci a oddelenie');
SELECT t.ok(t.roles('9000011') = 'employee,manager' AND t.roles('9000021') = 'employee,manager' AND t.mgr('9000022') = '9000021', 'bez 0032: vedúci a roly sú nastavené');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'employee_provisioned') = 8, 'bez 0032: audit o založení len pre osem nových účtov');
