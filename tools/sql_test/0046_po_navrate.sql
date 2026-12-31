-- Po návrate 0046 je všetko ako pred ňou (funkcie, práva, tabuľky); údaje z 0040 a 0045 ostali.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav46 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k)
    OR s.acl IS DISTINCT FROM (SELECT coalesce(p.proacl::text, '') FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  AND (SELECT count(*) FROM t.stav46) = (SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f'), 'po návrate 0046 sú funkcie a práva pôvodné');
SELECT t.ok(to_regclass('public.hr_overtime_orders') IS NULL AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'hr_imports' AND column_name LIKE 'orders%')
  AND (SELECT count(*) FROM public.hr_imports) > 0, 'po návrate 0046 nie je tabuľka ani stĺpce, 0045 ostáva');
