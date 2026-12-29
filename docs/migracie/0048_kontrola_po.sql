-- Kontrola PO migrácii 0048 (len čítanie): všetky štyri stĺpce majú byť t.
SELECT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = to_regclass('public.overtime_orders')) AND NOT has_table_privilege('authenticated', 'public.overtime_orders', 'SELECT, INSERT, UPDATE, DELETE')
         AND NOT has_table_privilege('anon', 'public.overtime_orders', 'SELECT') AS tabulka_chranena,
       has_function_privilege('authenticated', 'public.overtime_order_create(uuid,date,date,text)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.overtime_order_create(uuid,date,date,text)', 'EXECUTE')
         AND NOT has_function_privilege('authenticated', 'public.app_overtime_days(uuid,date)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.app_overtime_days(uuid,date)', 'EXECUTE') AS prava_sedia,
       position('app_overtime_days' IN pg_get_functiondef('public.settings_for_month(date,uuid)'::regprocedure)) > 0
         AND position('app_overtime_days' IN pg_get_functiondef('public.kiosk_month_settings(uuid,uuid,date)'::regprocedure)) > 0 AS funkcie_upravene,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
