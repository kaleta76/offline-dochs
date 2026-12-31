-- Kontrola PO migrácii 0052 (len čítanie): všetky štyri stĺpce majú byť t.
SELECT (SELECT bool_and(c.relrowsecurity) FROM pg_class c WHERE c.oid IN (to_regclass('public.hr_days'), to_regclass('public.client_punch_voids')))
         AND NOT has_table_privilege('authenticated', 'public.hr_days', 'SELECT, INSERT, UPDATE, DELETE') AND NOT has_table_privilege('authenticated', 'public.client_punch_voids', 'INSERT, UPDATE, DELETE')
         AND NOT has_table_privilege('anon', 'public.client_punch_voids', 'SELECT') AS tabulky_chranene,
       has_function_privilege('authenticated', 'public.request_client_punch_void(uuid,timestamptz,text,text,text)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.decide_client_punch_void(uuid,boolean)', 'EXECUTE')
         AND NOT has_function_privilege('anon', 'public.request_client_punch_void(uuid,timestamptz,text,text,text)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.client_void_export()', 'EXECUTE')
         AND NOT has_function_privilege('authenticated', 'public.hr_import_days(jsonb,uuid,text)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.hr_month_data(uuid,date)', 'EXECUTE') AS prava_sedia,
       position('hr_import_days' IN pg_get_functiondef('public.import_hr_data(jsonb,boolean)'::regprocedure)) > 0 AND position('hr_days' IN pg_get_functiondef('public.hr_month_data(uuid,date)'::regprocedure)) > 0
         AND position('client_punch_voids' IN pg_get_functiondef('public.my_approval_count()'::regprocedure)) > 0 AS funkcie_upravene,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
