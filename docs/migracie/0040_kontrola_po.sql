-- Kontrola PO migrácii 0040 (len čítanie): všetkých päť stĺpcov má byť t.
SELECT (SELECT count(*) = 3 AND bool_and(c.relrowsecurity) FROM pg_class c WHERE c.oid IN (to_regclass('public.hr_closures'), to_regclass('public.hr_absences'), to_regclass('public.hr_imports')))
         AND NOT has_table_privilege('authenticated', 'public.hr_absences', 'SELECT, INSERT, UPDATE, DELETE') AND NOT has_table_privilege('anon', 'public.hr_absences', 'SELECT') AS tabulky_chranene,
       has_function_privilege('authenticated', 'public.import_hr_data(jsonb,boolean)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.import_hr_data(jsonb,boolean)', 'EXECUTE')
         AND NOT has_function_privilege('authenticated', 'public.hr_month_data(uuid,date)', 'EXECUTE') AS prava_sedia,
       (SELECT count(*) = 8 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND position('public.month_locked(' IN p.prosrc) > 0) AS osem_funkcii_upravenych,
       position('hr_month_data' IN pg_get_functiondef('public.settings_for_month(date,uuid)'::regprocedure)) > 0
         AND position('hr_month_data' IN pg_get_functiondef('public.kiosk_month_settings(uuid,uuid,date)'::regprocedure)) > 0 AS mesiac_vidi_hr,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
