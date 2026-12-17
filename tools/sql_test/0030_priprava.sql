-- Príprava pred migráciou 0030 (deaktivácia účtu zamestnanca): odtlačky stavu, ktorý migrácia nesmie zmeniť, a údaje na test.
-- Spúšťa sa cez tools/sql_test/0030.sh po 0028 (a 0029) a pred 0030. Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A9 'a9000000-0000-4000-8000-000000000009'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B3 'b3000000-0000-4000-8000-000000000003'

-- Stĺpec banned_until a tabuľka relácií sú v skutočnej prihlasovacej službe (napodobenina ich nemá všetky): doplnia sa len v teste.
ALTER TABLE auth.users ADD COLUMN IF NOT EXISTS banned_until timestamptz;

-- 1. odtlačky stavu pred migráciou: nič z toho 0030 nesmie zmeniť (okrem šiestich funkcií kiosku, ktoré dostanú po jednej podmienke)
CREATE TABLE t.stav30 (k text PRIMARY KEY, v text);
INSERT INTO t.stav30 SELECT 'def:' || p.proname, pg_get_functiondef(p.oid)
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('kiosk_punch', 'kiosk_sync', 'kiosk_pin_login', 'kiosk_login_punch', 'kiosk_offline_pin_punch', 'kiosk_identify',
                     'kiosk_tap', 'kiosk_pin_enroll', 'kiosk_pin_set', 'kiosk_pin_reset', 'kiosk_pin_invite', 'kiosk_last_punch', 'kiosk_unverified_list', 'kiosk_unverified_act',
                     'kiosk_forgot_request', 'kiosk_correction_insert', 'kiosk_admin_overview', 'kiosk_by_key', 'kiosk_touch', 'app_punch_allowed', 'punches_chain', 'punches_transfer_lock',
                     'decide_correction', 'request_correction', 'purge_organization', 'delete_test_organization', 'guard_last_admin', 'has_role', 'my_organization', 'can_see', 'is_closed',
                     'org_export_begin', 'handle_new_user', 'employee_delete', 'employee_delete_summary', 'employee_delete_check', 'card_assign', 'card_revoke');
INSERT INTO t.stav30 SELECT 'acl:' || p.proname, coalesce(p.proacl::text, 'NULL')
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('kiosk_punch', 'kiosk_sync', 'kiosk_pin_login', 'kiosk_login_punch', 'kiosk_offline_pin_punch', 'kiosk_identify', 'kiosk_tap', 'purge_organization', 'decide_correction', 'employee_delete');
INSERT INTO t.stav30 SELECT 'pol:' || tablename, md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
  FROM pg_policies WHERE schemaname = 'public' AND tablename IN ('profiles', 'punches', 'corrections', 'user_roles', 'audit_log') GROUP BY tablename;
INSERT INTO t.stav30 SELECT 'trg:' || c.relname, string_agg(g.tgname, ',' ORDER BY g.tgname)
  FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace AND c.relname IN ('profiles', 'punches', 'user_roles', 'corrections') GROUP BY c.relname;
INSERT INTO t.stav30 SELECT 'trgdef:' || g.tgname, pg_get_triggerdef(g.oid)
  FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace AND c.relname IN ('profiles', 'punches', 'user_roles', 'corrections');
INSERT INTO t.stav30 SELECT 'cols:' || table_name, string_agg(column_name, ',' ORDER BY ordinal_position)
  FROM information_schema.columns WHERE table_schema = 'public' AND table_name IN ('profiles', 'punches', 'corrections', 'user_roles', 'audit_log') GROUP BY table_name;
INSERT INTO t.stav30 SELECT 'colgrants', md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name))
  FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name = 'profiles';
INSERT INTO t.stav30 SELECT 'spec', md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s;
INSERT INTO t.stav30 SELECT 'refs', md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r;
INSERT INTO t.stav30 SELECT 'drift_prof', (org_transfer.drift_cols() -> 'public.profiles')::text;
INSERT INTO t.stav30 SELECT 'drift_rest', md5((org_transfer.drift_cols() - 'public.profiles')::text);
INSERT INTO t.stav30 SELECT 'tables', string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public';
SELECT t.ok((SELECT count(*) FROM t.stav30 WHERE k LIKE 'def:%') >= 30 AND (SELECT count(*) FROM t.stav30) >= 70,
            'príprava: odtlačky stavu pred migráciou 0030 sú uložené (' || (SELECT count(*) FROM t.stav30) || ')');

-- 2. zamestnanci: A6 s kartou a PIN-om (kiosk), A7 a A8 bez karty (aplikácia), A9 druhý správca, A10 čistý účet, B3 v organizácii B
SELECT code AS inv_a FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = :'A1') \gset
SELECT code AS inv_b FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = :'B1') \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  (:'A6',  'a6@test',  jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000006')),
  (:'A7',  'a7@test',  jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000007')),
  (:'A8',  'a8@test',  jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000008')),
  (:'A9',  'a9@test',  jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000009')),
  (:'A10', 'a10@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000010')),
  (:'B3',  'b3@test',  jsonb_build_object('invite_code', :'inv_b', 'sap_id', '9000003'));
INSERT INTO public.user_roles (user_id, role) VALUES (:'A9', 'admin');
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT id AS kid_a FROM public.kiosks WHERE organization_id = :'org_a' AND label = 'Vchod A' \gset
SELECT t.tap(:'K1', t.fp('A6-karta')) ->> 'claim_code' AS cl_a6 \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_assign(:'cl_a6', :'A6') AS card_a6 \gset
SELECT public.app_punch_set(:'A6', false);
SELECT public.kiosk_pin_invite(:'A6') ->> 'code' AS code6 \gset
RESET ROLE;
SELECT t.enroll(:'K1', '9000006', :'code6', '507318') ->> 'result' AS en6 \gset
UPDATE public.employee_punch_options SET changed_at = now() - interval '30 days';
SELECT t.ok(:'en6' = 'ok' AND EXISTS (SELECT 1 FROM public.employee_cards WHERE user_id = :'A6' AND status = 'active') AND EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A6')
        AND NOT public.app_punch_allowed(:'A6', now()), 'príprava: A6 má kartu, PIN a razenie z aplikácie vypnuté');
-- relácia A6 (aby sa dalo overiť, že deaktivácia relácie zruší)
INSERT INTO auth.sessions (user_id) VALUES (:'A6'), (:'A7');
