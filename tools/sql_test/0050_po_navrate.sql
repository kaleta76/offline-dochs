-- Po návrate 0050: funkcie a práva sú presne ako pred migráciou, stĺpce ani spúšťač nie sú.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav50 s LEFT JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE p.oid IS NULL OR s.acl <> coalesce(p.proacl::text, '') OR s.def IS DISTINCT FROM pg_get_functiondef(p.oid)), 'funkcie sú ako pred 0050');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'profiles' AND column_name LIKE 'no_attendance%') AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'b_no_attendance_guard'), 'stĺpce a spúšťač nie sú');
