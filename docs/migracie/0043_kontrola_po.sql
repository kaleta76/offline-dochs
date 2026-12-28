-- Kontrola PO migrácii 0043 (len čítanie): všetky tri stĺpce majú byť t.
SELECT p.prosecdef AND 'search_path=""' = ANY (p.proconfig) AS funkcia_chranena,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS prihlaseny_smie,
       NOT has_function_privilege('anon', p.oid, 'EXECUTE') AS neprihlaseny_nesmie
  FROM pg_proc p WHERE p.oid = 'public.my_approval_count()'::regprocedure;
