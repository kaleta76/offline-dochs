-- Kontrola po návrate z 0029 (návratový skript spustený dvakrát): funkcie sú preč, všetko ostatné je nedotknuté. Spúšťa sa cez tools/sql_test/0029.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A9 'a9000000-0000-4000-8000-000000000009'
\set A14 'ae000000-0000-4000-8000-000000000014'
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('employee_delete', 'employee_delete_summary', 'employee_delete_check')), 'všetky tri funkcie sú preč');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav29 s WHERE s.k LIKE 'def:%'
              AND s.v IS DISTINCT FROM (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'existujúce funkcie sú presne pôvodné');
SELECT t.ok((SELECT v FROM t.stav29 WHERE k = 'tables') = (SELECT string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public'), 'zoznam tabuliek je rovnaký');
SELECT t.ok((SELECT v FROM t.stav29 WHERE k = 'spec') = (SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s)
        AND (SELECT v FROM t.stav29 WHERE k = 'refs') = (SELECT md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r), 'prenos organizácie je nezmenený');
SELECT t.ok(EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'employee.deleted') AND (SELECT count(*) FROM public.audit_log WHERE action = 'employee.deleted') = 4, 'záznamy auditu o zmazaných účtoch ostávajú (história sa nemaže)');
SELECT t.ok(EXISTS (SELECT 1 FROM public.profiles WHERE id = :'A14') AND EXISTS (SELECT 1 FROM public.profiles WHERE id = :'A9'), 'ostatné účty sú na mieste');
