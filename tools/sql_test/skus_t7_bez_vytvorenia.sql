-- Režim bez vytvárania účtov (vytvor=0) na organizácii, kde zo zoznamu žiadny účet nie je: nič nevznikne a nič sa nezmení.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.profiles WHERE organization_id = (SELECT id FROM public.organizations WHERE name = 'SKUS TEST') AND sap_id ~ '^90000(1[1-5]|2[1-3]|31|41)$'), 'bez vytvárania: žiadny účet nevznikol');
SELECT t.ok(t.snap() = (SELECT v FROM t.skus_stav WHERE k = 'snap'), 'bez vytvárania: zvyšok databázy je nezmenený');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action IN ('employee_provisioned', 'approval.deputy_set')), 'bez vytvárania: žiadny audit');
