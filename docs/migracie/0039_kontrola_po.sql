-- Kontrola PO migrácii 0039 (len čítanie): všetkých päť stĺpcov má byť t.
SELECT (SELECT count(*) = 20 AND bool_and(p.prosecdef AND 'search_path=""' = ANY (p.proconfig)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
          AND (p.proname LIKE 'absence\_%' OR p.proname IN ('decide_absence', 'decide_absence_cancel', 'kiosk_absence'))) AS dvadsat_funkcii,
       has_function_privilege('anon', 'public.kiosk_absence(text,text,uuid,text,jsonb)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.absence_request(text,date,date,int,uuid)', 'EXECUTE')
         AND NOT has_function_privilege('authenticated', 'public.absence_create(uuid,uuid,uuid,text,date,date,int,text)', 'EXECUTE') AS prava_sedia,
       (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.absence_requests'::regclass) AND has_table_privilege('authenticated', 'public.absence_requests', 'SELECT')
         AND NOT has_table_privilege('authenticated', 'public.absence_requests', 'INSERT, UPDATE, DELETE') AND NOT has_table_privilege('anon', 'public.absence_requests', 'SELECT') AS tabulka_chranena,
       position('absence' IN pg_get_functiondef('public.kiosk_approval_decide(text,text,uuid,text,uuid,boolean)'::regprocedure)) > 0
         AND position('absence_requests' IN pg_get_functiondef('public.kiosk_approval_list(text,text,uuid)'::regprocedure)) > 0 AS kiosk_upraveny,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
