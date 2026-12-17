-- Kontrola po návrate z 0030 (návratový skript spustený dvakrát): všetko je v pôvodnom stave, účty neaktívnych sa dajú znova prihlásiť. Spúšťa sa cez tools/sql_test/0030.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A9 'a9000000-0000-4000-8000-000000000009'
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('employee_set_active', 'employee_active_summary', 'employee_inactive_list', 'employee_active_check', 'punches_active_guard')), 'nové funkcie sú preč');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deactivated_at')
        AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'b_punches_active_guard'), 'stĺpec aj spúšťač sú preč');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'def:%'
              AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'všetky funkcie (aj šesť upravených funkcií kiosku) sú presne pôvodné')
;
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'acl:%'
              AND s.v IS DISTINCT FROM (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'práva funkcií sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'pol:%'
              AND s.v IS DISTINCT FROM (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND tablename = substr(s.k, 5))), 'politiky RLS sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'trg:%'
              AND s.v IS DISTINCT FROM (SELECT string_agg(g.tgname, ',' ORDER BY g.tgname) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace AND c.relname = substr(s.k, 5))), 'spúšťače sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'cols:%'
              AND s.v IS DISTINCT FROM (SELECT string_agg(column_name, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = substr(s.k, 6))), 'stĺpce tabuliek sú pôvodné');
SELECT t.ok((SELECT v FROM t.stav30 WHERE k = 'colgrants') = (SELECT md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name)) FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name = 'profiles'), 'práva k stĺpcom profilov sú pôvodné');
SELECT t.ok((SELECT v FROM t.stav30 WHERE k = 'tables') = (SELECT string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public'), 'zoznam tabuliek je rovnaký');
SELECT t.ok((SELECT v FROM t.stav30 WHERE k = 'spec') = (SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s)
        AND (SELECT v FROM t.stav30 WHERE k = 'refs') = (SELECT md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r)
        AND (org_transfer.drift_cols() -> 'public.profiles')::text = (SELECT v FROM t.stav30 WHERE k = 'drift_prof'), 'prenos organizácie je nezmenený');
-- zákaz prihlásenia, ktorý nastavila migrácia, sa po návrate zruší; ručne nastavený (A9, +3 dni) ostáva
SELECT t.ok((SELECT banned_until IS NULL FROM auth.users WHERE id = :'A7') AND (SELECT banned_until IS NULL FROM auth.users WHERE id = :'A6')
        AND (SELECT banned_until > now() + interval '55 years' FROM auth.users WHERE id = :'A9'),
            'účet deaktivovaného (A7) je po návrate znova prihlásiteľný; ručne nastavený (veľmi dlhý) zákaz inému účtu ostal');
SELECT t.ok(EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'employee.deactivated') AND EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'employee.reactivated'), 'záznamy auditu o deaktivácii a aktivácii ostávajú (história sa nemaže)');
SELECT t.ok(EXISTS (SELECT 1 FROM public.profiles WHERE id = :'A7') AND EXISTS (SELECT 1 FROM public.punches WHERE user_id = :'A6'), 'zamestnanci a ich razenia sú na mieste');
-- po návrate funguje kiosk ako pred 0030
SELECT gen_random_uuid() AS cu \gset
SELECT t.kp('1111111111111111111111111111111111111111111111111111111111111111', t.fp('A6-karta'), 'WORK', 'IN', :'cu', now()) ->> 'result' AS r \gset
SELECT t.ok(:'r' = 'ok', 'po návrate funguje razenie kartou');
