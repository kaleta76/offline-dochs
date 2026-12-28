-- Testy migrácie 0041 (tools/sql_test/0041.sh).
SELECT t.ok(t.zoznam41() = 'ok:1', 'kiosk ukáže neprítomnosť z prvého dňa minulého mesiaca, staršiu ani zrušenú nie');
SELECT t.ok((SELECT string_agg(s.k, ';') FROM t.stav41 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.def IS DISTINCT FROM CASE WHEN p.prokind = 'f' THEN pg_get_functiondef(p.oid) END) = 'kiosk_absence(text,text,uuid,text,jsonb)', 'zmenila sa len funkcia kiosk_absence');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav41 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'práva ostali');
