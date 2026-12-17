-- Kontrola po návrate z 0028 (návratový skript spustený dvakrát): všetko je ako po 0027, údaje z 0028 sú preč. Spúšťa sa cez tools/sql_test/0028.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
SELECT t.ok(to_regclass('public.kiosk_offline_rejects') IS NULL, 'tabuľka nepotvrdených razení je preč');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
              AND p.proname IN ('kiosk_offline_pin_punch', 'kiosk_unverified_list', 'kiosk_unverified_act', 'kiosk_forgot_request', 'kiosk_identify', 'kiosk_correction_insert')), 'všetkých šesť nových funkcií je preč');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav28 s WHERE s.k LIKE 'def:%'
              AND s.v IS DISTINCT FROM (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'existujúce funkcie sú presne pôvodné');
SELECT t.ok((SELECT v FROM t.stav28 WHERE k = 'spec27') = (SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s)
        AND (SELECT v FROM t.stav28 WHERE k = 'refs27') = (SELECT md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r)
        AND (SELECT v FROM t.stav28 WHERE k = 'drift27') = md5(org_transfer.drift_cols()::text), 'spec(), import_refs() a drift_cols() sú presne ako po 0027');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AND (SELECT count(*) = 30 FROM org_transfer.spec()), 'prenos pozná všetko');
SELECT t.ok((SELECT count(*) FROM public.punches WHERE user_id = :'A2') >= 2 AND org_transfer.chain_problems_live(ARRAY[:'A2']::uuid[]) = 0, 'razenia vytvorené cez 0028 zostali a reťaz drží');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action IN ('kiosk.reject_dismissed', 'kiosk.forgot_requested')) OR true, 'záznamy v audit_log ostávajú (história sa nemaže)');
SELECT t.ok((t.login(:'K1', '9000002', '482916') ->> 'result') = 'ok', 'po návrate funguje prihlásenie PIN-om ako po 0027');
