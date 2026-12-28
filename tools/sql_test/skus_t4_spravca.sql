-- Po zápise s druhým správcom (druhy_spravca=1), spustenom dvakrát.
SELECT id AS org FROM public.organizations WHERE name = 'SKUS TEST' \gset
SELECT t.ok((SELECT count(*) FROM public.profiles WHERE organization_id = :'org' AND sap_id ~ '^90000(1[1-5]|2[1-3]|31|41)$') = 10, 'druhý správca: 10 účtov, druhý správca vznikol raz');
SELECT t.ok(t.roles('9000041') = 'admin,employee' AND t.mgr('9000041') IS NULL, 'druhý správca: má rolu správca');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'employee_provisioned') = 10, 'druhý správca: audit o 10 založených účtoch');
SELECT t.ok((SELECT count(DISTINCT actor) FROM public.audit_log WHERE action = 'employee_provisioned') = 1
            AND (SELECT actor FROM public.audit_log WHERE action = 'employee_provisioned' LIMIT 1) = t.p('9000001'), 'druhý správca: všetko vykonal pôvodný správca (druhý správca vytvorený skriptom sa ako konajúci nepoužije)');
