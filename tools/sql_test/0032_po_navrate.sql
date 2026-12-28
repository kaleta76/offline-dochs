-- Kontrola po návrate z 0032 (návratový skript spustený dvakrát): osem funkcií a dva stĺpce sú preč, všetko ostatné je presne pôvodné, rozhodnutia a audit ostali.
-- Spúšťa sa cez tools/sql_test/0032.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A10 'aa000000-0000-4000-8000-000000000010'
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('is_deputy_of', 'approval_basis', 'approvers_unavailable', 'can_approve_for',
            'set_deputy', 'set_strict_approval', 'approval_setup_summary', 'approval_exceptions')), 'osem nových funkcií je preč');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND column_name IN ('deputy_id', 'strict_approval'))
        AND NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'profiles_deputy_not_self') AND NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname = 'profiles_deputy_idx'), 'stĺpce, obmedzenie a index sú preč');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav32 s WHERE s.k LIKE 'fdef:%' AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = substr(s.k, 6)))
        AND (SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind IN ('f', 'p')) = (SELECT count(*) FROM t.stav32 WHERE k LIKE 'fdef:%'),
            'všetky funkcie (aj upravené a org_transfer.spec a import_refs) sú presne pôvodné a ich počet je pôvodný');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav32 s WHERE s.k LIKE 'facl:%' AND s.v IS DISTINCT FROM (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.oid::regprocedure::text = substr(s.k, 6))), 'práva funkcií sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav32 s WHERE s.k LIKE 'pol:%'
              AND s.v IS DISTINCT FROM (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies
                                         WHERE schemaname = 'public' AND tablename = substr(s.k, 5) AND NOT (tablename = 'month_closures' AND policyname = 'closures insert')))
        AND (SELECT v FROM t.stav32 WHERE k = 'closures_insert') = (SELECT with_check FROM pg_policies WHERE tablename = 'month_closures' AND policyname = 'closures insert'), 'politiky RLS (aj „closures insert“) sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav32 s WHERE s.k LIKE 'cols:%'
              AND s.v IS DISTINCT FROM (SELECT string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = substr(s.k, 6))), 'stĺpce tabuliek sú pôvodné');
SELECT t.ok((SELECT v FROM t.stav32 WHERE k = 'tables') = (SELECT string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public')
        AND (SELECT v FROM t.stav32 WHERE k = 'triggers') = (SELECT md5(string_agg(pg_get_triggerdef(g.oid), '|' ORDER BY g.tgname, g.tgrelid::regclass::text)) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid
                                                              WHERE NOT g.tgisinternal AND c.relnamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace)), 'tabuľky a spúšťače sú rovnaké');
SELECT t.ok(NOT EXISTS (SELECT grantee, privilege_type, column_name FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name IN ('profiles', 'organizations') EXCEPT SELECT * FROM t.colgr32)
        AND NOT EXISTS (SELECT * FROM t.colgr32 EXCEPT SELECT grantee, privilege_type, column_name FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name IN ('profiles', 'organizations')), 'práva na stĺpce sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT * FROM org_transfer.spec() EXCEPT SELECT * FROM t.spec32) AND NOT EXISTS (SELECT * FROM t.spec32 EXCEPT SELECT * FROM org_transfer.spec())
        AND NOT EXISTS (SELECT * FROM org_transfer.import_refs() EXCEPT SELECT * FROM t.refs32) AND NOT EXISTS (SELECT * FROM t.refs32 EXCEPT SELECT * FROM org_transfer.import_refs())
        AND org_transfer.drift_cols()::text = (SELECT v FROM t.stav32 WHERE k = 'drift'), 'prenos organizácie je nezmenený');
SELECT t.ok((SELECT v FROM t.stav32 WHERE k = 'profiles_data') = (SELECT md5(string_agg(to_jsonb(p)::text, '|' ORDER BY p.id)) FROM public.profiles p), 'profily sú rovnaké ako pred migráciou');
-- rozhodnutia a audit ostali
SELECT t.ok((SELECT count(*) >= 10 FROM public.corrections WHERE status <> 'pending') AND EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'approval.deputy_set')
        AND EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'correction_approved' AND details ->> 'as' = 'deputy'), 'schválené opravy a audit (aj záznamy so značkou „as“ a zápisy approval.*) ostali');
-- po návrate platia staré pravidlá: vedúci a správca schvaľujú, bývalý zástupca nie
SELECT t.mkcorr(:'A10') AS n1 \gset
SELECT t.mkcorr(:'A10') AS n2 \gset
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A8', :'n1'), '%Nemáte oprávnenie%');
SELECT t.dec(:'A7', :'n1', true);
SELECT t.dec(:'A1', :'n2', true);
SELECT t.ok((SELECT count(*) = 2 FROM public.corrections WHERE id IN (:'n1', :'n2') AND status = 'approved'), 'po návrate schvaľuje vedúci a správca ako pred 0032');
SELECT t.cnt(:'A8', format('SELECT count(*) FROM public.profiles WHERE id = %L', :'A10')) AS vid \gset
SELECT t.ok(:'vid' = '0', 'po návrate zástupca tím nevidí (can_see je pôvodná)');
SELECT t.must_fail(format('SELECT t.close_(%L, %L)', :'A8', :'A10'), '%row-level security%');
SELECT t.close_(:'A7', :'A10');
SELECT t.cnt(:'A1', 'WITH d AS (DELETE FROM public.month_closures WHERE year = 2020 AND month = 1 RETURNING 1) SELECT count(*) FROM d') AS dl \gset
SELECT t.ok(:'dl' = '1', 'po návrate uzavrie mesiac vedúci; správca ho vráti');
