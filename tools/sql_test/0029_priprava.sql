-- Príprava pred migráciou 0029 (zmazanie účtu zamestnanca bez razení): odtlačky stavu, ktorý migrácia nesmie zmeniť, a údaje na test.
-- Spúšťa sa cez tools/sql_test/0029.sh po 0028 a pred 0029. Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A9 'a9000000-0000-4000-8000-000000000009'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set A11 'ab000000-0000-4000-8000-000000000011'
\set A12 'ac000000-0000-4000-8000-000000000012'
\set A13 'ad000000-0000-4000-8000-000000000013'
\set A14 'ae000000-0000-4000-8000-000000000014'
\set B3 'b3000000-0000-4000-8000-000000000003'

-- 1. odtlačky stavu pred migráciou: nič z toho 0029 nesmie zmeniť
CREATE TABLE t.stav29 (k text PRIMARY KEY, v text);
INSERT INTO t.stav29 SELECT 'def:' || p.proname, md5(pg_get_functiondef(p.oid))
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('kiosk_punch', 'kiosk_tap', 'kiosk_sync', 'kiosk_pin_login', 'kiosk_login_punch', 'kiosk_pin_enroll', 'kiosk_identify', 'kiosk_offline_pin_punch',
                     'kiosk_admin_overview', 'app_punch_allowed', 'punches_chain', 'decide_correction', 'purge_organization', 'delete_test_organization', 'guard_last_admin',
                     'has_role', 'my_organization', 'can_see', 'org_export_begin', 'handle_new_user', 'is_closed');
INSERT INTO t.stav29 SELECT 'acl:' || p.proname, coalesce(p.proacl::text, 'NULL')
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('purge_organization', 'delete_test_organization', 'decide_correction', 'kiosk_admin_overview');
INSERT INTO t.stav29 SELECT 'pol:' || tablename, md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
  FROM pg_policies WHERE schemaname = 'public' AND tablename IN ('profiles', 'punches', 'corrections', 'user_roles', 'audit_log') GROUP BY tablename;
INSERT INTO t.stav29 SELECT 'trg:' || c.relname, md5(string_agg(pg_get_triggerdef(g.oid), '|' ORDER BY g.tgname))
  FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace AND c.relname IN ('profiles', 'punches', 'user_roles', 'corrections') GROUP BY c.relname;
INSERT INTO t.stav29 SELECT 'cols:' || table_name, string_agg(column_name, ',' ORDER BY ordinal_position)
  FROM information_schema.columns WHERE table_schema = 'public' AND table_name IN ('profiles', 'punches', 'corrections', 'user_roles', 'audit_log') GROUP BY table_name;
INSERT INTO t.stav29 SELECT 'spec', md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s;
INSERT INTO t.stav29 SELECT 'refs', md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r;
INSERT INTO t.stav29 SELECT 'drift', md5(org_transfer.drift_cols()::text);
INSERT INTO t.stav29 SELECT 'tables', string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public';
INSERT INTO t.stav29 SELECT 'punches', md5(string_agg(id || user_id::text || record_hash, '|' ORDER BY id)) FROM public.punches;
SELECT t.ok((SELECT count(*) FROM t.stav29 WHERE k LIKE 'def:%') = 21 AND (SELECT count(*) FROM t.stav29) >= 40,
            'príprava: odtlačky stavu pred migráciou 0029 sú uložené (' || (SELECT count(*) FROM t.stav29) || ')');

-- 2. ďalší zamestnanci organizácie A a B (vymyslené osobné čísla)
SELECT code AS inv_a FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = :'A1') \gset
SELECT code AS inv_b FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = :'B1') \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  (:'A6',  'a6@test',  jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000006')),
  (:'A7',  'a7@test',  jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000007')),
  (:'A8',  'a8@test',  jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000008')),
  (:'A9',  'a9@test',  jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000009')),
  (:'A10', 'a10@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000010')),
  (:'A11', 'a11@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000011')),
  (:'A12', 'a12@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000012')),
  (:'A13', 'a13@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000013')),
  (:'A14', 'a14@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000014')),
  (:'B3',  'b3@test',  jsonb_build_object('invite_code', :'inv_b', 'sap_id', '9000003'));
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset

-- A7 je vedúci A6; A9 je druhý správca; A14 má razenie
INSERT INTO public.user_roles (user_id, role) VALUES (:'A7', 'manager'), (:'A9', 'admin');
UPDATE public.profiles SET manager_id = :'A7' WHERE id = :'A6';

-- A6: čistý zamestnanec so všetkým, čo sa pri zmazaní má vziať so sebou (karta, PIN, vstupenka kiosku, zariadenie, žiadosti, voľby, odmietnuté razenie z kiosku)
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
SELECT t.login(:'K1', '9000006', '507318') ->> 'result' AS lg6 \gset
INSERT INTO public.devices (user_id, organization_id, device_token_hash, status)
VALUES (:'A6', :'org_a', encode(sha256(convert_to(repeat('6', 64), 'UTF8')), 'hex'), 'pending');
INSERT INTO public.corrections (user_id, code, direction, at_time, reason, status) VALUES
  (:'A6', 'WORK', 'IN', now() - interval '2 days', 'čakajúca oprava', 'pending'),
  (:'A6', 'WORK', 'OUT', now() - interval '2 days', 'zamietnutá oprava', 'rejected');
INSERT INTO public.personnel_requests (user_id, requested_number) VALUES (:'A6', '9000016');
INSERT INTO public.notification_preferences (user_id, new_devices) VALUES (:'A6', true);
INSERT INTO public.correction_auto_approvals (user_id, manager_id) VALUES (:'A6', :'A7');
INSERT INTO public.kiosk_offline_rejects (organization_id, kiosk_id, user_id, client_uuid, direction, code, client_time, reason)
VALUES (:'org_a', :'kid_a', :'A6', gen_random_uuid(), 'IN', 'WORK', now() - interval '1 hour', 'bad_pin');
SELECT t.ok(:'en6' = 'ok' AND :'lg6' = 'ok' AND EXISTS (SELECT 1 FROM public.kiosk_logins WHERE user_id = :'A6') AND EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A6')
        AND EXISTS (SELECT 1 FROM public.employee_cards WHERE user_id = :'A6' AND status = 'active') AND EXISTS (SELECT 1 FROM public.employee_punch_options WHERE user_id = :'A6'),
            'príprava: A6 má kartu, PIN, vstupenku, voľbu razenia');

-- ostatní zamestnanci, každý s jednou prekážkou zmazania
INSERT INTO public.corrections (user_id, code, direction, at_time, reason, status, decided_by, decided_at)
VALUES (:'A10', 'WORK', 'IN', now() - interval '3 days', 'schválená oprava', 'approved', :'A1', now());
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, device_token) VALUES
  (gen_random_uuid(), :'A14', 'WORK', 'IN', now() - interval '30 hours', NULL),
  (gen_random_uuid(), :'A14', 'WORK', 'OUT', now() - interval '28 hours', NULL);
-- A11 nemá razenie, ale má žiadosť o zneplatnenie (umelý stav: razenie patrí A3, bez toho by žiadosť vzniknúť nemohla)
INSERT INTO public.punch_void_requests (punch_id, user_id, requested_by, reason)
VALUES ((SELECT min(id) FROM public.punches WHERE user_id = :'A3'), :'A11', :'A1', 'umelá žiadosť na test');
INSERT INTO public.month_closures (user_id, year, month, closed_by) VALUES (:'A12', 2026, 9, :'A1');
INSERT INTO public.month_closure_snapshots (organization_id, user_id, year, month) SELECT :'org_a'::uuid, :'A13'::uuid, 2026, 9
 WHERE NOT EXISTS (SELECT 1 FROM public.month_closure_snapshots WHERE user_id = :'A13');
CREATE TABLE t.pred29 AS SELECT (SELECT count(*) FROM public.punches) AS punches, (SELECT count(*) FROM public.profiles) AS profiles,
  (SELECT count(*) FROM public.profiles WHERE organization_id = :'org_b') AS profiles_b, (SELECT count(*) FROM public.corrections) AS corrections,
  (SELECT count(*) FROM auth.users) AS users, (SELECT count(*) FROM public.user_roles) AS roles;
