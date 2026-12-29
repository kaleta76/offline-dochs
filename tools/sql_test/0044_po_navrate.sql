-- Po návrate 0044: funkcie, práva a politika sú ako pred migráciou.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav44 s WHERE s.k <> 'punches_app_guard()' AND s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k AND p.prokind = 'f')), 'funkcie sú pôvodné');
SELECT t.ok(position('10 minutes' IN pg_get_functiondef('public.punches_app_guard()'::regprocedure)) = 0, 'spúšťač je pôvodný');
SELECT t.ok(has_table_privilege('authenticated', 'public.punches', 'INSERT') AND NOT has_any_column_privilege('anon', 'public.punches', 'INSERT'), 'právo na tabuľku je späť');
SELECT t.ok((SELECT p.with_check = s.with_check FROM pg_policies p, t.pol44 s WHERE p.tablename = 'month_closures' AND p.policyname = 'closures insert'), 'politika je pôvodná');
