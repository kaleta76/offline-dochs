-- Príprava pred migráciou 0028 (PIN na kiosku bez siete, nepotvrdené razenia, zabudnuté razenie): odtlačky stavu, ktorý migrácia nesmie zmeniť, a údaje
-- na test (kiosky, karty, PIN-y). Spúšťa sa cez tools/sql_test/0028.sh po 0027 a pred 0028. Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A4 'a4000000-0000-4000-8000-000000000004'
\set A5 'a5000000-0000-4000-8000-000000000005'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set B2 'b2000000-0000-4000-8000-000000000002'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set K2 '2222222222222222222222222222222222222222222222222222222222222222'
\set KB '3333333333333333333333333333333333333333333333333333333333333333'
\set K4 '5555555555555555555555555555555555555555555555555555555555555555'

-- 1. odtlačky stavu pred migráciou
CREATE TABLE t.stav28 (k text PRIMARY KEY, v text);
INSERT INTO t.stav28 SELECT 'def:' || p.proname, md5(pg_get_functiondef(p.oid))
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('kiosk_punch', 'kiosk_tap', 'kiosk_sync', 'kiosk_pin_login', 'kiosk_login_punch', 'kiosk_pin_enroll', 'kiosk_pin_set', 'kiosk_pin_reset', 'kiosk_pin_invite',
                     'kiosk_admin_overview', 'app_punch_allowed', 'kiosk_pin_failed', 'kiosk_pin_blocked', 'kiosk_last_punch', 'kiosk_by_key', 'kiosk_touch', 'kiosk_register',
                     'kiosk_approve', 'kiosk_revoke', 'card_assign', 'card_revoke', 'punches_chain', 'decide_correction', 'org_export_begin', 'is_closed');
INSERT INTO t.stav28 SELECT 'acl:' || p.proname, coalesce(p.proacl::text, 'NULL')
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('kiosk_tap', 'kiosk_sync', 'kiosk_pin_login', 'kiosk_login_punch', 'kiosk_pin_set', 'kiosk_pin_reset', 'kiosk_admin_overview', 'decide_correction');
INSERT INTO t.stav28 SELECT 'pol:punches', md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
  FROM pg_policies WHERE schemaname = 'public' AND tablename = 'punches';
INSERT INTO t.stav28 SELECT 'pol:corrections', md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
  FROM pg_policies WHERE schemaname = 'public' AND tablename = 'corrections';
INSERT INTO t.stav28 SELECT 'grants:' || table_name, md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name))
  FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name IN ('punches', 'corrections', 'kiosk_pins', 'kiosks', 'kiosk_logins') GROUP BY table_name;
INSERT INTO t.stav28 SELECT 'cols:' || table_name, string_agg(column_name, ',' ORDER BY ordinal_position)
  FROM information_schema.columns WHERE table_schema = 'public' AND table_name IN ('punches', 'corrections', 'kiosk_pins', 'kiosks', 'kiosk_logins') GROUP BY table_name;
INSERT INTO t.stav28 SELECT 'spec27', md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s;
INSERT INTO t.stav28 SELECT 'refs27', md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r;
INSERT INTO t.stav28 SELECT 'drift27', md5(org_transfer.drift_cols()::text);
SELECT t.ok((SELECT count(*) FROM t.stav28) >= 40 AND (SELECT count(*) = 25 FROM t.stav28 WHERE k LIKE 'def:%'), 'príprava: odtlačky stavu pred migráciou 0028 sú uložené (' || (SELECT count(*) FROM t.stav28) || ', z toho funkcií ' || (SELECT count(*) FROM t.stav28 WHERE k LIKE 'def:%') || ')');

-- 2. ďalší zamestnanci organizácie A: A4 (zámky) a A5 (uzavretý mesiac)
SELECT code AS inv_a FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = :'A1') \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  (:'A4', 'a4@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000004')),
  (:'A5', 'a5@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000005'));

-- 3. pomocné volania ako kiosk (anon) alebo serverová funkcia (service_role); SET LOCAL ROLE platí do konca príkazu
CREATE FUNCTION t.login(k text, sap text, pin text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_pin_login(k, sap, pin); END $$;
CREATE FUNCTION t.enroll(k text, sap text, code text, pin text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_pin_enroll(k, sap, code, pin); END $$;
CREATE FUNCTION t.lpunch(k text, lid uuid, code text, dir text, cu uuid) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_login_punch(k, lid, code, dir, cu); END $$;
CREATE FUNCTION t.tap(k text, fp text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_tap(k, fp); END $$;
CREATE FUNCTION t.pinset(k text, fp text, pin text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_pin_set(k, fp, pin); END $$;
CREATE FUNCTION t.reset_kiosks() RETURNS void LANGUAGE sql AS $$ UPDATE public.kiosks SET pin_fail_n = 0, pin_fail_since = NULL $$;

-- 4. kiosky: dva v organizácii A (K1 hlavný, K2 druhý), jeden v B, jeden v A na zrušenie (K4)
SET ROLE anon;
SELECT public.kiosk_register(:'K1', 'Vchod A') ->> 'pairing_code' AS pc1 \gset
SELECT public.kiosk_register(:'K2', 'Druhy vchod') ->> 'pairing_code' AS pc2 \gset
SELECT public.kiosk_register(:'K4', 'Zrusit') ->> 'pairing_code' AS pc4 \gset
SELECT public.kiosk_register(:'KB', 'Vchod B') ->> 'pairing_code' AS pcb \gset
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_approve(:'pc1', 'Vchod A') AS kid_a \gset
SELECT public.kiosk_approve(:'pc2', 'Druhy vchod') AS kid_a2 \gset
SELECT public.kiosk_approve(:'pc4', 'Zrusit') AS kid_a4 \gset
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.kiosk_approve(:'pcb', 'Vchod B') AS kid_b \gset
RESET ROLE;

-- 5. karty A2, A3, B2 a ich PIN-y (karta + kiosk_pin_set), PIN-y A4 a A5 cez kód (kiosk_pin_invite + kiosk_pin_enroll)
SELECT t.tap(:'K1', t.fp('A2-karta')) ->> 'claim_code' AS cl_a2 \gset
SELECT t.tap(:'K1', t.fp('A3-karta')) ->> 'claim_code' AS cl_a3 \gset
SELECT t.tap(:'KB', t.fp('B2-karta')) ->> 'claim_code' AS cl_b2 \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_assign(:'cl_a2', :'A2') AS card_a2 \gset
SELECT public.card_assign(:'cl_a3', :'A3') AS card_a3 \gset
SELECT public.kiosk_org_options_set(NULL, true);
SELECT public.app_punch_set(:'A2', false);
SELECT public.app_punch_set(:'A4', false);
SELECT public.app_punch_set(:'A5', false);
SELECT public.kiosk_pin_invite(:'A4') ->> 'code' AS code4 \gset
SELECT public.kiosk_pin_invite(:'A5') ->> 'code' AS code5 \gset
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.card_assign(:'cl_b2', :'B2') AS card_b2 \gset
RESET ROLE;
SELECT t.pinset(:'K1', t.fp('A2-karta'), '482916') ->> 'result' AS ps2 \gset
SELECT t.pinset(:'K1', t.fp('A3-karta'), '135790') ->> 'result' AS ps3 \gset
SELECT t.pinset(:'KB', t.fp('B2-karta'), '715396') ->> 'result' AS ps_b2 \gset
SELECT t.enroll(:'K1', '9000004', :'code4', '264913') ->> 'result' AS en4 \gset
SELECT t.enroll(:'K1', '9000005', :'code5', '713094') ->> 'result' AS en5 \gset
-- Voľba „razenie z aplikácie“ platí od okamihu zmeny (razenie s časom pred zmenou sa ešte berie ako z aplikácie), preto sa zmena v teste posunie do minulosti.
UPDATE public.employee_punch_options SET changed_at = now() - interval '30 days';
SELECT t.ok(:'ps2' = 'ok' AND :'ps3' = 'ok' AND :'ps_b2' = 'ok' AND :'en4' = 'ok' AND :'en5' = 'ok'
        AND (SELECT count(*) = 5 FROM public.kiosk_pins) AND NOT public.app_punch_allowed(:'A2', now()) AND public.app_punch_allowed(:'A3', now())
        AND NOT public.app_punch_allowed(:'A4', now()) AND NOT public.app_punch_allowed(:'A5', now()),
            'príprava: päť PIN-ov (A2, A3, B2 kartou, A4, A5 kódom); A2, A4, A5 majú razenie z aplikácie vypnuté, A3 zapnuté; prihlásenie PIN-om je zapnuté len v organizácii A');
