-- Po druhom zápise: nič sa nezdvojilo, ručná zmena sa dorovnala.
SELECT id AS org FROM public.organizations WHERE name = 'SKUS TEST' \gset
SELECT t.ok((SELECT count(*) FROM public.profiles WHERE organization_id = :'org' AND sap_id ~ '^90000(1[1-5]|2[1-3]|31)$') = 9, 'znova: stále 9 účtov');
SELECT t.ok((SELECT v FROM t.skus_stav WHERE k = 'plan_users') = (SELECT md5(string_agg(to_jsonb(u)::text, '|' ORDER BY u.id)) FROM auth.users u JOIN public.profiles p ON p.id = u.id
              WHERE p.organization_id = :'org' AND u.raw_app_meta_data ->> 'skusobna_struktura' = '1'), 'znova: prihlasovacie účty sa druhýkrát nezmenili (heslá, identity ani značky)');
SELECT t.ok((SELECT count(*) FROM auth.identities) = (SELECT count(*) FROM auth.users u WHERE u.raw_app_meta_data ->> 'skusobna_struktura' = '1'), 'znova: identity sa nezdvojili');
SELECT t.ok(t.mgr('9000013') = '9000011' AND (SELECT department FROM public.profiles WHERE id = t.p('9000013')) = 'Budova A', 'znova: A1 má opäť vedúceho a oddelenie');
SELECT t.ok(t.roles('9000011') = 'employee,manager', 'znova: VED1 má opäť rolu manažér');
SELECT t.ok(t.dep('9000021') = '9000022' AND t.dep('9000011') = '9000012', 'znova: zástupcovia sú opäť nastavení');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'employee_provisioned') = 9, 'znova: audit o založení účtu sa nezdvojil');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'approval.deputy_set') = 3, 'znova: audit zástupcov pribudol len pri obnovenom zástupcovi VED2');
SELECT t.ok(t.snap() = (SELECT v FROM t.skus_stav WHERE k = 'snap'), 'znova: zvyšok databázy je nezmenený');
