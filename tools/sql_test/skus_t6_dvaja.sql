-- Organizácia s dvoma správcami a určeným správcom (spravca=f1000000).
SELECT id AS org FROM public.organizations WHERE name = 'SKUS DVA' \gset
SELECT t.ok((SELECT count(*) FROM public.profiles WHERE organization_id = :'org' AND sap_id ~ '^90000(1[1-5]|2[1-3]|31)$') = 9, 'dvaja správcovia: 9 účtov vznikli');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'employee_provisioned' AND actor = 'f1000000-0000-4000-8000-000000000001' AND target IN (SELECT id::text FROM public.profiles WHERE organization_id = :'org')) = 9,
            'dvaja správcovia: konal určený správca');
SELECT t.ok((SELECT count(*) FROM public.user_roles WHERE role = 'admin' AND user_id IN (SELECT id FROM public.profiles WHERE organization_id = :'org')) = 2, 'dvaja správcovia: správcov je stále dvaja');
SELECT t.ok((SELECT count(*) FROM public.profiles c JOIN public.profiles m ON m.id = c.manager_id WHERE c.organization_id = :'org' AND m.sap_id = '9000011') = 3, 'dvaja správcovia: tím VED1 má troch členov');
