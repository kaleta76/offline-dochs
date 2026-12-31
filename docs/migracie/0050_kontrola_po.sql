-- Kontrola PO migrácii 0050 (len čítanie): všetky štyri stĺpce majú byť t.
SELECT (SELECT count(*) = 5 FROM pg_trigger g WHERE g.tgname = 'b_no_attendance_guard' AND g.tgenabled = 'O') AS spustace_su,
       has_function_privilege('authenticated', 'public.no_attendance_list()', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.no_attendance_list()', 'EXECUTE')
         AND NOT has_function_privilege('anon', 'public.employee_no_attendance_set(uuid,boolean,date)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.no_attendance(uuid,timestamptz)', 'EXECUTE')
         AND NOT has_column_privilege('authenticated', 'public.profiles', 'no_attendance_from', 'UPDATE') AS prava_sedia,
       (SELECT count(*) = 8 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND position('public.no_attendance(' IN p.prosrc) > 0 AND p.proname <> 'no_attendance_guard') AS funkcie_upravene,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
