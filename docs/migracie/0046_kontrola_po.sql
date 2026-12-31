-- Kontrola PO migrácii 0046 (len čítanie): všetky štyri stĺpce majú byť t.
SELECT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = to_regclass('public.hr_overtime_orders'))
         AND NOT has_table_privilege('authenticated', 'public.hr_overtime_orders', 'SELECT, INSERT, UPDATE, DELETE') AND NOT has_table_privilege('anon', 'public.hr_overtime_orders', 'SELECT') AS tabulka_chranena,
       has_function_privilege('authenticated', 'public.import_hr_data(jsonb,boolean)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.hr_import_orders(jsonb,uuid,text)', 'EXECUTE')
         AND NOT has_function_privilege('anon', 'public.hr_import_orders(jsonb,uuid,text)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.hr_month_data(uuid,date)', 'EXECUTE') AS prava_sedia,
       position('hr_import_orders' IN pg_get_functiondef('public.import_hr_data(jsonb,boolean)'::regprocedure)) > 0
         AND position('hr_overtime_orders' IN pg_get_functiondef('public.hr_month_data(uuid,date)'::regprocedure)) > 0 AS funkcie_upravene,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
