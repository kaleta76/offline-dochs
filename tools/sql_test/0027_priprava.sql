-- Príprava pred migráciou 0027 (kiosk PIN a prepínač razenia): odtlačky stavu, ktorý migrácia nesmie zmeniť. Spúšťa sa cez tools/sql_test/0027.sh
-- po 0024, 0025 a 0026 a pred 0027. Tabuľka t.stav27 je len v teste.
CREATE TABLE t.stav27 (k text PRIMARY KEY, v text);
-- Práva (ACL) funkcií, ktoré 0027 len nahrádza: CREATE OR REPLACE ich nesmie zmeniť.
INSERT INTO t.stav27 SELECT 'acl:' || p.proname, coalesce(p.proacl::text, 'NULL')
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('kiosk_sync', 'kiosk_tap', 'kiosk_pin_set', 'kiosk_pin_reset', 'kiosk_admin_overview');
-- Funkcie, ktoré 0027 nemení vôbec (razenie kartou, párovanie, karty, spúšťač s hash reťazou).
INSERT INTO t.stav27 SELECT 'def:' || p.proname, md5(pg_get_functiondef(p.oid))
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('kiosk_punch', 'kiosk_register', 'kiosk_approve', 'kiosk_revoke', 'card_assign', 'card_revoke', 'punches_chain', 'kiosk_by_key', 'kiosk_touch', 'kiosk_admin_org', 'org_import_check');
INSERT INTO t.stav27 SELECT 'pol', md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
  FROM pg_policies WHERE schemaname = 'public' AND tablename = 'punches';
INSERT INTO t.stav27 SELECT 'grants', md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name))
  FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name = 'punches';
-- Zoznam tabuliek prenosu pred migráciou (26 riadkov z 0024) a stĺpce kiosks a kiosk_pins pred migráciou.
INSERT INTO t.stav27 SELECT 'spec26', md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s;
INSERT INTO t.stav27 SELECT 'refs26', md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r;
INSERT INTO t.stav27 SELECT 'drift24', md5(org_transfer.drift_cols()::text);
INSERT INTO t.stav27 SELECT 'cols:' || c.table_name, string_agg(c.column_name, ',' ORDER BY c.ordinal_position)
  FROM information_schema.columns c WHERE c.table_schema = 'public' AND c.table_name IN ('kiosks', 'kiosk_pins') GROUP BY c.table_name;
INSERT INTO t.stav27 SELECT 'export_begin', md5(pg_get_functiondef('public.org_export_begin(boolean)'::regprocedure));
INSERT INTO t.stav27 SELECT 'overview26', md5(pg_get_functiondef('public.kiosk_admin_overview()'::regprocedure));
INSERT INTO t.stav27 SELECT 'tap24', md5(pg_get_functiondef('public.kiosk_tap(text, text)'::regprocedure));
INSERT INTO t.stav27 SELECT 'sync24', md5(pg_get_functiondef('public.kiosk_sync(text)'::regprocedure));
INSERT INTO t.stav27 SELECT 'pinset24', md5(pg_get_functiondef('public.kiosk_pin_set(text, text, text)'::regprocedure));
INSERT INTO t.stav27 SELECT 'pinreset24', md5(pg_get_functiondef('public.kiosk_pin_reset(uuid)'::regprocedure));
SELECT t.ok((SELECT count(*) FROM t.stav27) >= 25, 'príprava: odtlačky stavu pred migráciou 0027 sú uložené');
