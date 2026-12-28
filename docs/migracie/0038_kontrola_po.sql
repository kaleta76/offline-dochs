-- Kontrola PO migrácii 0038 (len čítanie): všetkých päť stĺpcov má byť t.
SELECT (SELECT count(*) = 6 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('kiosk_phone_eligible', 'kiosk_phone_start',
          'kiosk_phone_poll', 'phone_login_claim', 'my_kiosk_phone_login', 'kiosk_phone_login_set') AND p.prosecdef AND 'search_path=""' = ANY (p.proconfig)) AS sest_funkcii,
       has_function_privilege('anon', 'public.kiosk_phone_poll(text,uuid)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.phone_login_claim(text,boolean)', 'EXECUTE')
         AND NOT has_function_privilege('authenticated', 'public.kiosk_phone_eligible(uuid,uuid)', 'EXECUTE') AS prava_sedia,
       NOT has_table_privilege('anon', 'public.kiosk_phone_logins', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.kiosk_phone_logins', 'SELECT') AS tabulka_skryta,
       position('telefón' IN pg_get_functiondef('public.kiosk_login_punch(text,uuid,text,text,uuid)'::regprocedure)) > 0
         AND position('''phone_login''' IN pg_get_functiondef('public.kiosk_sync(text)'::regprocedure)) > 0 AS funkcie_upravene,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
