-- Po dvojitom návrate 0039 je všetko ako pred migráciou; razenia ostávajú.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav39 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k)
    OR s.acl IS DISTINCT FROM (SELECT coalesce(p.proacl::text, '') FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  AND (SELECT count(*) FROM t.stav39) = (SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f'), 'po návrate sú funkcie a práva pôvodné');
SELECT t.ok(to_regclass('public.absence_requests') IS NULL
  AND (SELECT h FROM t.pol39) = (SELECT md5(string_agg(tablename || policyname || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY tablename, policyname)) FROM pg_policies WHERE schemaname = 'public'), 'po návrate nie je tabuľka a politiky sú pôvodné');
SELECT t.ok(EXISTS (SELECT 1 FROM public.punches WHERE device LIKE 'neprítomnosť %'), 'razenia z neprítomností po návrate ostávajú');
