SELECT t.ok((SELECT count(*) FROM t.stav37) = (SELECT count(*) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f')
  AND NOT EXISTS (SELECT 1 FROM public.kiosk_logins WHERE method = 'approval')
  AND (SELECT pg_get_constraintdef(oid) NOT LIKE '%approval%' FROM pg_constraint WHERE conname = 'kiosk_logins_method_check'), 'po návrate sú funkcie aj obmedzenie pôvodné');
