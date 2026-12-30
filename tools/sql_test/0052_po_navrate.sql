-- Po návrate 0052: funkcie a práva sú presne ako pred migráciou, stĺpce ani spúšťač nie sú.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav52 s LEFT JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE p.oid IS NULL OR s.acl <> coalesce(p.proacl::text, '') OR s.def IS DISTINCT FROM pg_get_functiondef(p.oid)), 'funkcie sú ako pred 0052');
SELECT t.ok(to_regclass('public.hr_days') IS NULL AND to_regclass('public.client_punch_voids') IS NULL AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'hr_imports' AND column_name LIKE 'days%')
  AND (SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f') = (SELECT count(*) FROM t.stav52), 'tabuľky, stĺpce ani nové funkcie nie sú');
