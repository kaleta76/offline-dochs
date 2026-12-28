-- Príprava pred migráciou 0035 (kiosk berie tlačidlá z konfigurácie z Accessu): odtlačky stavu, ktorý migrácia nesmie zmeniť, zrušený kiosk a verzie nastavení na test.
-- Spúšťa sa cez tools/sql_test/0035.sh po reťazci kiosku (0024 až 0028), po skutočnej tabuľke settings_versions a funkciách verzií z 0022 a pred 0035.
-- Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
\set A1 'a1000000-0000-4000-8000-000000000001'

-- 1. odtlačky stavu pred migráciou: nič z toho 0035 nesmie zmeniť (len pribudne funkcia kiosk_terminal_config)
CREATE TABLE t.stav35 (k text PRIMARY KEY, v text);
INSERT INTO t.stav35 SELECT 'def:' || p.proname, md5(pg_get_functiondef(p.oid))
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('kiosk_sync', 'kiosk_punch', 'kiosk_tap', 'kiosk_by_key', 'kiosk_touch', 'kiosk_register', 'kiosk_forgot_request', 'settings_version_for', 'settings_month_now',
                     'punches_chain', 'decide_correction', 'is_closed', 'handle_new_user');
INSERT INTO t.stav35 SELECT 'acl:' || p.proname, coalesce(p.proacl::text, 'NULL')
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('kiosk_sync', 'kiosk_punch', 'kiosk_tap', 'kiosk_by_key', 'settings_version_for');
INSERT INTO t.stav35 SELECT 'pol:' || tablename, md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
  FROM pg_policies WHERE schemaname = 'public' GROUP BY tablename;
INSERT INTO t.stav35 SELECT 'cols:' || table_name, string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position)
  FROM information_schema.columns WHERE table_schema = 'public' GROUP BY table_name;
INSERT INTO t.stav35 SELECT 'tables', string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public';
INSERT INTO t.stav35 SELECT 'trg:' || g.tgname || ':' || g.tgrelid::regclass, pg_get_triggerdef(g.oid) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid
  WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace;
INSERT INTO t.stav35 SELECT 'spec', md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s;
SELECT t.ok((SELECT count(*) FROM t.stav35) > 40 AND (SELECT count(*) = 13 FROM t.stav35 WHERE k LIKE 'def:%'), 'príprava: odtlačky stavu pred 0035 sú uložené (' || (SELECT count(*) FROM t.stav35) || ')');
SELECT t.ok(to_regprocedure('public.kiosk_terminal_config(text)') IS NULL, 'príprava: funkcia kiosk_terminal_config pred 0035 neexistuje');

-- 2. zrušený kiosk v organizácii A (jeho kľúč nesmie dostať konfiguráciu)
SELECT id AS kid_zrusit FROM public.kiosks WHERE label = 'Zrusit' \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_revoke(:'kid_zrusit', 'test');
RESET ROLE;
SELECT t.ok((SELECT status FROM public.kiosks WHERE id = :'kid_zrusit') <> 'active', 'príprava: kiosk Zrusit je zrušený');

-- 3. organizácie: A (kiosk Vchod A) má verzie nastavení, B (kiosk Vchod B) žiadnu
CREATE TABLE t.org (k text PRIMARY KEY, id uuid NOT NULL);
INSERT INTO t.org SELECT 'A', organization_id FROM public.kiosks WHERE label = 'Vchod A';
INSERT INTO t.org SELECT 'B', organization_id FROM public.kiosks WHERE label = 'Vchod B';
SELECT t.ok((SELECT count(*) FROM t.org) = 2 AND (SELECT id FROM t.org WHERE k = 'A') <> (SELECT id FROM t.org WHERE k = 'B'), 'príprava: dve rôzne organizácie s kioskom');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.settings_versions WHERE organization_id = (SELECT id FROM t.org WHERE k = 'B')), 'príprava: organizácia B nemá verzie nastavení');
