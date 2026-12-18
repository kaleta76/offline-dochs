-- Po skúške bez zápisu (zapis=0): nič nevzniklo ani sa nezmenilo.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.profiles WHERE organization_id = (SELECT id FROM public.organizations WHERE name = 'SKUS TEST') AND sap_id ~ '^90000(1[1-5]|2[1-3]|31|41)$'),
            'skúška: žiadny účet zo zoznamu nevznikol');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM auth.users WHERE raw_app_meta_data ->> 'skusobna_struktura' = '1'), 'skúška: v auth.users nie je žiadny účet skriptu');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action IN ('employee_provisioned', 'approval.deputy_set')), 'skúška: žiadny záznam auditu nevznikol');
SELECT t.ok(t.snap() = (SELECT v FROM t.skus_stav WHERE k = 'snap'), 'skúška: zvyšok databázy je nezmenený');
SELECT t.ok((SELECT count(*) FROM auth.identities) = 0, 'skúška: nevznikla žiadna identita');
