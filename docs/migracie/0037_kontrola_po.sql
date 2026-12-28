-- Kontrola PO migrácii 0037 (len čítanie): všetkých päť stĺpcov má byť t.
SELECT (SELECT count(*) = 6 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('kiosk_approval_team', 'kiosk_approver', 'kiosk_approval_info',
          'kiosk_approval_login', 'kiosk_approval_list', 'kiosk_approval_decide') AND p.prosecdef AND 'search_path=""' = ANY (p.proconfig)) AS sest_funkcii,
       has_function_privilege('anon', 'public.kiosk_approval_decide(text,text,uuid,text,uuid,boolean)', 'EXECUTE') AS kiosk_moze,
       NOT has_function_privilege('anon', 'public.kiosk_approver(public.kiosks,text,uuid)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.kiosk_approval_team(uuid,uuid)', 'EXECUTE') AS interne_klient_nevola,
       (SELECT pg_get_constraintdef(oid) LIKE '%approval%' FROM pg_constraint WHERE conname = 'kiosk_logins_method_check') AS vstupenka_approval,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
