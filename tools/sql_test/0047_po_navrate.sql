-- Po návrate 0047 je všetko ako pred ňou.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav47 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k)
    OR s.acl IS DISTINCT FROM (SELECT coalesce(p.proacl::text, '') FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  AND (SELECT count(*) FROM t.stav47) = (SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f'), 'po návrate 0047 sú funkcie a práva pôvodné');
SELECT t.ok(to_regclass('public.hr_batches') IS NULL AND to_regclass('public.hr_streams') IS NULL AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'kiosks' AND column_name LIKE 'waiting%')
  AND to_regclass('public.hr_overtime_orders') IS NOT NULL, 'po návrate 0047 nie sú tabuľky ani stĺpce, 0046 ostáva');
