-- Po návrate 0045 je všetko ako pred ňou (funkcie, práva, tabuľky); údaje z 0040 ostali.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav45 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k)
    OR s.acl IS DISTINCT FROM (SELECT coalesce(p.proacl::text, '') FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  AND (SELECT count(*) FROM t.stav45) = (SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f'), 'po návrate 0045 sú funkcie a práva pôvodné');
SELECT t.ok(to_regclass('public.hr_client_punches') IS NULL AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'hr_imports' AND column_name LIKE 'client%')
  AND (SELECT count(*) FROM public.hr_imports) > 0, 'po návrate 0045 nie je tabuľka ani stĺpce, 0040 ostáva');
