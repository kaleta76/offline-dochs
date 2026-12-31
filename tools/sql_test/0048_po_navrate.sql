-- Po návrate 0048 je všetko ako pred ňou.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav48 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k)
    OR s.acl IS DISTINCT FROM (SELECT coalesce(p.proacl::text, '') FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  AND (SELECT count(*) FROM t.stav48) = (SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f'), 'po návrate 0048 sú funkcie a práva pôvodné');
SELECT t.ok(to_regclass('public.overtime_orders') IS NULL AND to_regclass('public.hr_batches') IS NOT NULL, 'po návrate 0048 nie je tabuľka, 0047 ostáva');
