-- Kontrola PO migrácii 0042 (len čítanie): všetky tri stĺpce majú byť t.
SELECT bool_and(position('_actor <> _uid THEN _actor END' IN p.prosrc) > 0 AND position('_actor <> _uid THEN now() END' IN p.prosrc) > 0) AS od_veduceho,
       count(*) = 2 AND bool_and(p.prosecdef AND 'search_path=""' = ANY (p.proconfig)) AS funkcie_chranene,
       NOT bool_or(has_function_privilege('anon', p.oid, 'EXECUTE') OR has_function_privilege('authenticated', p.oid, 'EXECUTE')) AS len_interne
  FROM pg_proc p WHERE p.oid IN ('public.absence_create(uuid,uuid,uuid,text,date,date,int,text)'::regprocedure, 'public.absence_prolong(uuid,uuid,uuid,date)'::regprocedure);
