-- Kontrola PO migrácii 0041 (len čítanie): všetky tri stĺpce majú byť t.
SELECT position('a.date_to >= (date_trunc(''month'', today) - interval ''1 month'')::date' IN p.prosrc) > 0 AND position('today - 31' IN p.prosrc) = 0 AS minuly_mesiac,
       p.prosecdef AND 'search_path=""' = ANY (p.proconfig) AS funkcia_chranena,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS kiosk_smie
  FROM pg_proc p WHERE p.oid = 'public.kiosk_absence(text,text,uuid,text,jsonb)'::regprocedure;
