-- Testy migrácie 0028 (PIN na kiosku bez siete, nepotvrdené razenia, zabudnuté razenie z kiosku); spúšťa sa až po nej (tools/sql_test/0028.sh).
-- Zlyhanie ukončí test chybou "TEST ZLYHAL". Údaje sú vymyslené (osobné čísla 9000001 až 9000099, PIN-y len v tomto teste), žiadne reálne.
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
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset
SELECT id AS kid_a FROM public.kiosks WHERE organization_id = :'org_a' AND label = 'Vchod A' \gset
SELECT id AS kid_a2 FROM public.kiosks WHERE organization_id = :'org_a' AND label = 'Druhy vchod' \gset
SELECT id AS kid_b FROM public.kiosks WHERE organization_id = :'org_b' \gset
SELECT id AS kid_a4 FROM public.kiosks WHERE organization_id = :'org_a' AND label = 'Zrusit' \gset
SELECT count(*) AS cor0 FROM public.corrections WHERE user_id = :'A2' \gset

-- Pomocné volania. t.opp: serverová funkcia aplikácie (service_role), ostatné: kiosk (anon).
CREATE FUNCTION t.opp(k text, sap text, pin text, code text, dir text, cu uuid, ct timestamptz) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN SET LOCAL ROLE service_role; RETURN public.kiosk_offline_pin_punch(k, sap, pin, code, dir, cu, ct); END $$;
CREATE FUNCTION t.ulist(k text, fp text, lid uuid) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_unverified_list(k, fp, lid); END $$;
CREATE FUNCTION t.uact(k text, fp text, lid uuid, rid uuid, act text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_unverified_act(k, fp, lid, rid, act); END $$;
CREATE FUNCTION t.forgot(k text, fp text, lid uuid, code text, dir text, at_t timestamptz) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_forgot_request(k, fp, lid, code, dir, at_t); END $$;

-- ===== 1. štruktúra, práva a nemennosť ostatných funkcií
SELECT t.ok((SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.kiosk_offline_rejects'::regclass), 'nová tabuľka má zapnuté RLS');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.table_privileges WHERE table_schema = 'public' AND table_name = 'kiosk_offline_rejects' AND grantee IN ('anon', 'authenticated', 'PUBLIC'))
        AND NOT EXISTS (SELECT 1 FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name = 'kiosk_offline_rejects' AND grantee IN ('anon', 'authenticated', 'PUBLIC')),
            'nová tabuľka nemá pre klienta žiadne právo (ani na stĺpce)');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.must_fail('SELECT * FROM public.kiosk_offline_rejects', 'permission denied%');
RESET ROLE;
SET ROLE anon;
SELECT t.must_fail('SELECT * FROM public.kiosk_offline_rejects', 'permission denied%');
RESET ROLE;
SELECT t.ok(NOT has_function_privilege('anon', 'public.kiosk_offline_pin_punch(text, text, text, text, text, uuid, timestamptz)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.kiosk_offline_pin_punch(text, text, text, text, text, uuid, timestamptz)', 'EXECUTE')
        AND has_function_privilege('service_role', 'public.kiosk_offline_pin_punch(text, text, text, text, text, uuid, timestamptz)', 'EXECUTE'),
            'kiosk_offline_pin_punch (PIN v čitateľnej podobe) volá len service_role, nie prehliadač kiosku');
SELECT t.ok(has_function_privilege('anon', 'public.kiosk_unverified_list(text, text, uuid)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_unverified_list(text, text, uuid)', 'EXECUTE')
        AND has_function_privilege('anon', 'public.kiosk_unverified_act(text, text, uuid, uuid, text)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_unverified_act(text, text, uuid, uuid, text)', 'EXECUTE')
        AND has_function_privilege('anon', 'public.kiosk_forgot_request(text, text, uuid, text, text, timestamptz)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_forgot_request(text, text, uuid, text, text, timestamptz)', 'EXECUTE'),
            'funkcie pre zamestnanca na kiosku volá kiosk (anon) aj prihlásený');
SELECT t.ok(NOT has_function_privilege('anon', 'public.kiosk_identify(public.kiosks, text, uuid)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.kiosk_identify(public.kiosks, text, uuid)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.kiosk_correction_insert(uuid, text, text, timestamptz, text)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.kiosk_correction_insert(uuid, text, text, timestamptz, text)', 'EXECUTE'),
            'interné funkcie nevolá klient');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.routine_privileges WHERE routine_schema = 'public' AND grantee = 'PUBLIC'
              AND routine_name IN ('kiosk_offline_pin_punch', 'kiosk_unverified_list', 'kiosk_unverified_act', 'kiosk_forgot_request', 'kiosk_identify', 'kiosk_correction_insert')),
            'PUBLIC nemá právo na žiadnu novú funkciu');
SELECT t.ok((SELECT bool_and(p.proconfig::text LIKE '%search_path=%') AND bool_and(p.prosecdef) AND count(*) = 6 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
              AND p.proname IN ('kiosk_offline_pin_punch', 'kiosk_unverified_list', 'kiosk_unverified_act', 'kiosk_forgot_request', 'kiosk_identify', 'kiosk_correction_insert')),
            'šesť nových funkcií: SECURITY DEFINER, pevný search_path, bez preťažení');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav28 s WHERE s.k LIKE 'def:%'
              AND s.v IS DISTINCT FROM (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))),
            'žiadna existujúca funkcia sa nezmenila (kiosk_punch, kiosk_tap, kiosk_pin_login, kiosk_login_punch, decide_correction, punches_chain a ďalšie)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav28 s WHERE s.k LIKE 'acl:%'
              AND s.v IS DISTINCT FROM (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'práva existujúcich funkcií sú rovnaké');
SELECT t.ok((SELECT v FROM t.stav28 WHERE k = 'pol:punches') = (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'punches')
        AND (SELECT v FROM t.stav28 WHERE k = 'pol:corrections') = (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'corrections'),
            'politiky na punches a corrections sa nezmenili');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav28 s WHERE s.k LIKE 'grants:%'
              AND s.v IS DISTINCT FROM (SELECT md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name))
                                          FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name = substr(s.k, 8)))
        AND NOT EXISTS (SELECT 1 FROM t.stav28 s WHERE s.k LIKE 'cols:%'
              AND s.v IS DISTINCT FROM (SELECT string_agg(column_name, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = substr(s.k, 6))),
            'práva a stĺpce punches, corrections, kiosks, kiosk_pins a kiosk_logins sa nezmenili');

-- ===== 2. kiosk_offline_pin_punch: správny PIN
SELECT gen_random_uuid() AS u1 \gset
SELECT now() - interval '5 minutes' AS ct1 \gset
SELECT t.opp(:'K1', '9000002', '482916', 'WORK', 'IN', :'u1', :'ct1') AS r_ok \gset
SELECT t.ok(:'r_ok'::jsonb = '{"result": "accepted"}'::jsonb, 'správny PIN: odpoveď je len „accepted“');
SELECT t.ok((SELECT source = 'terminal' AND kiosk_id = :'kid_a' AND device = 'kiosk: Vchod A · PIN offline' AND user_id = :'A2' AND code = 'WORK' AND direction = 'IN'
                    AND abs(extract(epoch FROM (client_time - :'ct1'::timestamptz))) < 0.001 AND device_id IS NULL AND device_verification = 'verified'
               FROM public.punches WHERE client_uuid = :'u1'::uuid), 'razenie vzniklo: zdroj terminál, overené z kiosku, čas z hodín kiosku, device s príponou „ · PIN offline“');
SELECT t.ok(org_transfer.chain_problems_live(ARRAY[:'A2']::uuid[]) = 0 AND (SELECT record_hash ~ '^[0-9a-f]{64}$' FROM public.punches WHERE client_uuid = :'u1'::uuid), 'hash reťaz razenia je v poriadku');
SELECT t.opp(:'K1', '9000002', '482916', 'WORK', 'IN', :'u1', :'ct1') AS r_dup \gset
SELECT t.ok(:'r_dup'::jsonb = '{"result": "accepted"}'::jsonb AND (SELECT count(*) = 1 FROM public.punches WHERE client_uuid = :'u1'::uuid), 'zopakovaná položka po výpadku siete: opäť accepted a jedno razenie');
SELECT t.ok((SELECT fail_n = 0 FROM public.kiosk_pins WHERE user_id = :'A2') AND (SELECT pin_fail_n = 0 FROM public.kiosks WHERE id = :'kid_a'), 'správny PIN nezmenil počítadlá');

-- ===== 3. kiosk_offline_pin_punch: odpoveď nezávisí od tajomstva (žiadna veštba) a zlé prípady sa zapíšu
SELECT gen_random_uuid() AS uw \gset
SELECT t.opp(:'K1', '9000002', '000019', 'WORK', 'OUT', :'uw', now() - interval '4 minutes') AS r_wrong \gset
SELECT gen_random_uuid() AS uu \gset
SELECT t.opp(:'K1', '9000098', '482916', 'WORK', 'OUT', :'uu', now() - interval '4 minutes') AS r_unknown \gset
SELECT gen_random_uuid() AS un \gset
SELECT t.opp(:'K1', '9000001', '482916', 'WORK', 'OUT', :'un', now() - interval '4 minutes') AS r_nopin \gset
SELECT gen_random_uuid() AS up \gset
SELECT t.opp(:'K1', '9000003', '135790', 'WORK', 'OUT', :'up', now() - interval '4 minutes') AS r_pon \gset
SELECT t.ok(:'r_wrong'::jsonb = '{"result": "accepted"}'::jsonb AND :'r_unknown'::jsonb = :'r_wrong'::jsonb AND :'r_nopin'::jsonb = :'r_wrong'::jsonb AND :'r_pon'::jsonb = :'r_wrong'::jsonb
        AND :'r_ok'::jsonb = :'r_wrong'::jsonb, 'zlý PIN, neznáme číslo, zamestnanec bez PIN-u aj so zapnutým razením z aplikácie dávajú presne tú istú odpoveď ako správny PIN');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.punches WHERE client_uuid IN (:'uw'::uuid, :'uu'::uuid, :'un'::uuid, :'up'::uuid)), 'žiadny z týchto štyroch pokusov nevytvoril razenie');
SELECT t.ok((SELECT count(*) = 1 FROM public.kiosk_offline_rejects WHERE client_uuid = :'uw'::uuid AND user_id = :'A2' AND reason = 'bad_pin' AND status = 'open' AND kiosk_id = :'kid_a' AND direction = 'OUT' AND code = 'WORK')
        AND (SELECT count(*) = 1 FROM public.kiosk_offline_rejects WHERE client_uuid = :'un'::uuid AND user_id = :'A1' AND reason = 'not_allowed')
        AND (SELECT count(*) = 1 FROM public.kiosk_offline_rejects WHERE client_uuid = :'up'::uuid AND user_id = :'A3' AND reason = 'not_allowed')
        AND NOT EXISTS (SELECT 1 FROM public.kiosk_offline_rejects WHERE client_uuid = :'uu'::uuid), 'zlý PIN, bez PIN-u a razenie z aplikácie sa zapíšu ako nepotvrdené; neznáme číslo nie');
SELECT t.ok((SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.offline_pin_unknown' AND details ->> 'client_uuid' = :'uu'), 'neznáme číslo: jeden záznam v audit_log');
SELECT t.opp(:'K1', '9000098', '482916', 'WORK', 'OUT', :'uu', now() - interval '4 minutes') AS r_unknown2 \gset
SELECT t.opp(:'K1', '9000002', '000019', 'WORK', 'OUT', :'uw', now() - interval '4 minutes') AS r_wrong2 \gset
SELECT t.ok(:'r_unknown2'::jsonb = '{"result": "accepted"}'::jsonb AND :'r_wrong2'::jsonb = '{"result": "accepted"}'::jsonb
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.offline_pin_unknown' AND details ->> 'client_uuid' = :'uu')
        AND (SELECT fail_n = 1 FROM public.kiosk_pins WHERE user_id = :'A2') AND (SELECT count(*) = 1 FROM public.kiosk_offline_rejects WHERE client_uuid = :'uw'::uuid),
            'zopakovaná zlá položka nič nespočíta ani nezapíše druhýkrát');
SELECT t.ok((SELECT fail_n = 1 AND locked_until IS NULL FROM public.kiosk_pins WHERE user_id = :'A2') AND (SELECT pin_fail_n = 0 AND pin_fail_since IS NULL FROM public.kiosks WHERE id = :'kid_a'),
            'zlý PIN z fronty sa počíta do počítadla zamestnanca, ale nie do online počítadla kiosku');
SELECT t.ok((SELECT count(*) = 3 FROM public.audit_log WHERE action = 'kiosk.offline_pin_rejected' AND target = :'kid_a')
        AND NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action LIKE 'kiosk.offline_%'
              AND (coalesce(target, '') || coalesce(details::text, '')) ~ '(482916|135790|715396|000019|264913|713094|9000001|9000002|9000003|9000004|9000005|9000098)'),
            'audit_log: tri odmietnutia a žiadny PIN ani osobné číslo');

-- ===== 4. chybné údaje sa odmietnu bez vedľajších účinkov
SELECT gen_random_uuid() AS ub \gset
SELECT t.opp(:'K1', '90000', '482916', 'WORK', 'IN', :'ub', now()) ->> 'result' AS b1 \gset
SELECT t.opp(:'K1', '9000002', '12345', 'WORK', 'IN', :'ub', now()) ->> 'result' AS b2 \gset
SELECT t.opp(:'K1', '9000002', 'abcdef', 'WORK', 'IN', :'ub', now()) ->> 'result' AS b3 \gset
SELECT t.opp(:'K1', '9000002', '482916', 'WORK', 'X', :'ub', now()) ->> 'result' AS b4 \gset
SELECT t.opp(:'K1', '9000002', '482916', 'WORK', 'IN', NULL, now()) ->> 'result' AS b5 \gset
SELECT t.opp(:'K1', '9000002', '482916', 'WORK', 'IN', :'ub', NULL) ->> 'result' AS b6 \gset
SELECT t.opp(:'K1', '9000002', '482916', NULL, 'IN', :'ub', now()) ->> 'result' AS b7 \gset
SELECT t.opp(:'K1', '9000002', '482916', 'NOPE', 'IN', :'ub', now()) ->> 'result' AS b8 \gset
SELECT t.opp(:'K1', '9000002', '482916', 'WORK', 'IN', :'ub', now() + interval '11 minutes') ->> 'result' AS b9 \gset
SELECT t.opp(:'K1', '9000002', '482916', 'WORK', 'IN', :'ub', now() - interval '15 days') ->> 'result' AS b10 \gset
SELECT t.ok(:'b1' = 'bad_request' AND :'b2' = 'bad_request' AND :'b3' = 'bad_request' AND :'b4' = 'bad_request' AND :'b5' = 'bad_request' AND :'b6' = 'bad_request' AND :'b7' = 'bad_request'
        AND :'b8' = 'bad_code' AND :'b9' = 'bad_time' AND :'b10' = 'bad_time', 'zlý formát: bad_request; neznámy kód: bad_code; čas mimo okna 14 dní dozadu a 10 minút dopredu: bad_time');
SELECT t.opp(:'K1', '9000002', '482916', 'WORK', 'IN', gen_random_uuid(), now() - interval '13 days') ->> 'result' AS b11 \gset
SELECT t.ok(:'b11' = 'accepted' AND (SELECT count(*) = 2 FROM public.punches WHERE user_id = :'A2' AND device LIKE '%· PIN offline'), 'tesne v okne (13 dní dozadu) sa prijme');
SELECT t.ok((SELECT count(*) = 3 FROM public.kiosk_offline_rejects) AND (SELECT fail_n = 1 FROM public.kiosk_pins WHERE user_id = :'A2'), 'chybné údaje nevytvorili odmietnutie ani nezvýšili počítadlo');
-- kiosk, ktorý neexistuje alebo je zrušený
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_revoke(:'kid_a4'::uuid, 'test');
RESET ROLE;
SELECT t.must_fail(format('SELECT t.opp(%L, %L, %L, %L, %L, gen_random_uuid(), now())', :'K4', '9000002', '482916', 'WORK', 'IN'), 'Zariadenie nie je schválené%');
SELECT t.must_fail(format('SELECT t.opp(%L, %L, %L, %L, %L, gen_random_uuid(), now())', repeat('9', 64), '9000002', '482916', 'WORK', 'IN'), 'Zariadenie nie je schválené%');
SET ROLE anon;
SELECT t.must_fail(format('SELECT public.kiosk_offline_pin_punch(%L, %L, %L, %L, %L, gen_random_uuid(), now())', :'K1', '9000002', '482916', 'WORK', 'IN'), 'permission denied%');
SELECT t.must_fail(format('SELECT public.kiosk_unverified_list(%L, NULL, gen_random_uuid())', :'K4'), 'Zariadenie nie je schválené%');
RESET ROLE;

-- ===== 5. zámok zamestnanca (A4), správny PIN z fronty zámok neblokuje
SELECT t.opp(:'K1', '9000004', '000019', 'WORK', 'IN', gen_random_uuid(), now() - interval '3 minutes') ->> 'result' AS l1 \gset
SELECT t.opp(:'K1', '9000004', '000019', 'WORK', 'IN', gen_random_uuid(), now() - interval '3 minutes') ->> 'result' AS l2 \gset
SELECT t.opp(:'K1', '9000004', '000019', 'WORK', 'IN', gen_random_uuid(), now() - interval '3 minutes') ->> 'result' AS l3 \gset
SELECT t.opp(:'K1', '9000004', '000019', 'WORK', 'IN', gen_random_uuid(), now() - interval '3 minutes') ->> 'result' AS l4 \gset
SELECT t.ok((SELECT fail_n = 4 AND locked_until IS NULL FROM public.kiosk_pins WHERE user_id = :'A4'), 'štyri zlé PIN-y z fronty: ešte bez zámku');
SELECT t.opp(:'K1', '9000004', '000019', 'WORK', 'IN', gen_random_uuid(), now() - interval '3 minutes') ->> 'result' AS l5 \gset
SELECT t.ok((SELECT fail_n = 5 AND locked_until > now() + interval '14 minutes' FROM public.kiosk_pins WHERE user_id = :'A4')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.pin_locked' AND target = :'A4' AND (details ->> 'failures')::int = 5 AND (details ->> 'offline')::boolean AND NOT (details ->> 'until_reset')::boolean),
            'piaty zlý PIN z fronty zamkne online prihlásenie na 15 minút a zapíše audit');
SELECT t.reset_kiosks();
SELECT t.login(:'K1', '9000004', '264913') AS lock_online \gset
SELECT t.ok(:'lock_online'::jsonb = '{"result": "bad_login"}'::jsonb, 'počas zámku online prihlásenie ani so správnym PIN-om neprejde');
SELECT gen_random_uuid() AS ul \gset
SELECT t.opp(:'K1', '9000004', '264913', 'WORK', 'IN', :'ul', now() - interval '3 minutes') ->> 'result' AS lok \gset
SELECT t.ok(:'lok' = 'accepted' AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'ul'::uuid AND user_id = :'A4')
        AND (SELECT fail_n = 5 FROM public.kiosk_pins WHERE user_id = :'A4'), 'správny PIN z fronty prejde aj počas zámku a počítadlo nevynuluje');
UPDATE public.kiosk_pins SET fail_n = 14, locked_until = NULL WHERE user_id = :'A4';
SELECT t.opp(:'K1', '9000004', '000019', 'WORK', 'IN', gen_random_uuid(), now() - interval '3 minutes') ->> 'result' AS l15 \gset
SELECT t.ok((SELECT fail_n = 15 FROM public.kiosk_pins WHERE user_id = :'A4')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.pin_locked' AND target = :'A4' AND (details ->> 'failures')::int = 15 AND (details ->> 'until_reset')::boolean AND (details ->> 'offline')::boolean),
            'pätnásty zlý PIN: zámok do zrušenia PIN-u správcom (audit s until_reset)');
SELECT t.opp(:'K1', '9000004', '000019', 'WORK', 'IN', gen_random_uuid(), now() - interval '3 minutes') ->> 'result' AS l16 \gset
SELECT gen_random_uuid() AS ul2 \gset
SELECT t.opp(:'K1', '9000004', '264913', 'WORK', 'OUT', :'ul2', now() - interval '2 minutes') ->> 'result' AS lok2 \gset
SELECT t.ok((SELECT fail_n = 15 FROM public.kiosk_pins WHERE user_id = :'A4') AND (SELECT count(*) = 2 FROM public.audit_log WHERE action = 'kiosk.pin_locked' AND target = :'A4')
        AND :'lok2' = 'accepted' AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'ul2'::uuid), 'ďalšie zlé PIN-y počítadlo za 15 nezvyšujú; správny PIN z fronty aj tak prejde');
SELECT t.ok((SELECT pin_fail_n = 1 FROM public.kiosks WHERE id = :'kid_a'), 'online počítadlo kiosku zvýšil len jeden online pokus, nie offline položky');

-- razenie s časom pred zmenou voľby „razenie z aplikácie“ ešte patrí aplikácii (rovnako ako online), po zmene kiosk
UPDATE public.employee_punch_options SET changed_at = now() - interval '1 minute' WHERE user_id = :'A4';
SELECT gen_random_uuid() AS ug1 \gset
SELECT gen_random_uuid() AS ug2 \gset
SELECT t.opp(:'K1', '9000004', '264913', 'WORK', 'IN', :'ug1', now() - interval '5 minutes') ->> 'result' AS g1 \gset
SELECT t.opp(:'K1', '9000004', '264913', 'WORK', 'IN', :'ug2', now() - interval '20 seconds') ->> 'result' AS g2 \gset
SELECT t.ok(:'g1' = 'accepted' AND :'g2' = 'accepted' AND NOT EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'ug1'::uuid) AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'ug2'::uuid)
        AND (SELECT reason = 'not_allowed' FROM public.kiosk_offline_rejects WHERE client_uuid = :'ug1'::uuid), 'čas pred zmenou voľby: odmietnuté (not_allowed), čas po zmene: razenie vznikne');
UPDATE public.employee_punch_options SET changed_at = now() - interval '30 days' WHERE user_id = :'A4';

-- ===== 6. vypnuté prihlásenie PIN-om, iná organizácia, limit kiosku
SELECT t.opp(:'KB', '9000002', '715396', 'WORK', 'IN', gen_random_uuid(), now() - interval '2 minutes') AS d0 \gset
SELECT t.ok(:'d0'::jsonb = '{"result": "disabled"}'::jsonb AND NOT EXISTS (SELECT 1 FROM public.punches WHERE user_id = :'B2' AND device LIKE '%· PIN offline') AND NOT EXISTS (SELECT 1 FROM public.kiosk_offline_rejects WHERE kiosk_id = :'kid_b'),
            'organizácia bez zapnutého prihlásenia PIN-om: disabled, nič sa nezapíše');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.kiosk_org_options_set(NULL, true);
RESET ROLE;
SELECT t.opp(:'KB', '9000002', '482916', 'WORK', 'IN', gen_random_uuid(), now() - interval '2 minutes') AS d1 \gset
SELECT t.opp(:'KB', '9000002', '715396', 'WORK', 'IN', gen_random_uuid(), now() - interval '2 minutes') AS d2 \gset
SELECT t.ok(:'d1'::jsonb = '{"result": "accepted"}'::jsonb AND :'d2'::jsonb = '{"result": "accepted"}'::jsonb AND NOT EXISTS (SELECT 1 FROM public.punches WHERE user_id = :'B2' AND device LIKE '%· PIN offline')
        AND (SELECT count(*) = 2 FROM public.kiosk_offline_rejects WHERE user_id = :'B2' AND reason = 'not_allowed' AND kiosk_id = :'kid_b'), 'B2 má razenie z aplikácie zapnuté: aj správny PIN sa odmietne (not_allowed)');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.app_punch_set(:'B2', false);
RESET ROLE;
UPDATE public.employee_punch_options SET changed_at = now() - interval '30 days' WHERE user_id = :'B2';
SELECT t.opp(:'KB', '9000002', '482916', 'WORK', 'IN', gen_random_uuid(), now() - interval '1 minute') AS d3 \gset
SELECT t.ok((SELECT fail_n = 1 FROM public.kiosk_pins WHERE user_id = :'B2') AND (SELECT fail_n = 1 FROM public.kiosk_pins WHERE user_id = :'A2') AND NOT EXISTS (SELECT 1 FROM public.punches WHERE user_id = :'B2' AND device LIKE '%· PIN offline'),
            'PIN zamestnanca z organizácie A so zhodným osobným číslom nepatrí B2: zlý PIN pre B2, A2 sa nedotkol');
SELECT gen_random_uuid() AS ub2 \gset
SELECT t.opp(:'KB', '9000002', '715396', 'WORK', 'IN', :'ub2', now() - interval '1 minute') ->> 'result' AS d4 \gset
SELECT t.ok(:'d4' = 'accepted' AND (SELECT device = 'kiosk: Vchod B · PIN offline' AND kiosk_id = :'kid_b' AND user_id = :'B2' FROM public.punches WHERE client_uuid = :'ub2'::uuid), 'správny PIN B2 na kiosku B prejde');
-- limit kiosku: 30 zlých pokusov za hodinu
INSERT INTO public.kiosk_offline_rejects (organization_id, kiosk_id, user_id, client_uuid, direction, code, client_time, reason)
  SELECT :'org_a', :'kid_a2', :'A2', gen_random_uuid(), 'IN', 'WORK', now() - interval '10 minutes', 'bad_pin' FROM generate_series(1, 30);
SELECT gen_random_uuid() AS ut \gset
SELECT t.opp(:'K2', '9000002', '482916', 'WORK', 'IN', :'ut', now() - interval '1 minute') AS th1 \gset
SELECT t.opp(:'K1', '9000002', '482916', 'WORK', 'OUT', gen_random_uuid(), now() - interval '90 seconds') AS th2 \gset
SELECT t.ok(:'th1'::jsonb = '{"result": "throttled"}'::jsonb AND NOT EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'ut'::uuid) AND :'th2'::jsonb = '{"result": "accepted"}'::jsonb,
            'po 30 zlých pokusoch na kiosku za hodinu sa ďalšie položky odložia (throttled), druhý kiosk nie je dotknutý');
UPDATE public.kiosk_offline_rejects SET created_at = now() - interval '2 hours' WHERE kiosk_id = :'kid_a2';
SELECT t.opp(:'K2', '9000002', '482916', 'WORK', 'IN', :'ut', now() - interval '1 minute') ->> 'result' AS th3 \gset
SELECT t.ok(:'th3' = 'accepted' AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'ut'::uuid AND kiosk_id = :'kid_a2'), 'po hodine sa kiosk odblokuje a položka prejde');
DELETE FROM public.kiosk_offline_rejects WHERE kiosk_id = :'kid_a2';

-- ===== 7. uzavretý mesiac (A5): správny aj zlý PIN dávajú rovnakú odpoveď, dôvody sa líšia len v databáze
SELECT now() - interval '3 days' AS ct5 \gset
INSERT INTO public.month_closures (user_id, year, month, closed_by)
  SELECT :'A5', extract(year FROM :'ct5'::timestamptz AT TIME ZONE 'Europe/Bratislava')::int, extract(month FROM :'ct5'::timestamptz AT TIME ZONE 'Europe/Bratislava')::int, :'A1';
SELECT gen_random_uuid() AS uc1 \gset
SELECT gen_random_uuid() AS uc2 \gset
SELECT t.opp(:'K1', '9000005', '713094', 'WORK', 'IN', :'uc1', :'ct5') AS c1 \gset
SELECT t.opp(:'K1', '9000005', '000019', 'WORK', 'IN', :'uc2', :'ct5') AS c2 \gset
SELECT t.ok(:'c1'::jsonb = '{"result": "accepted"}'::jsonb AND :'c2'::jsonb = :'c1'::jsonb AND NOT EXISTS (SELECT 1 FROM public.punches WHERE user_id = :'A5')
        AND (SELECT reason = 'closed_month' FROM public.kiosk_offline_rejects WHERE client_uuid = :'uc1'::uuid) AND (SELECT reason = 'bad_pin' FROM public.kiosk_offline_rejects WHERE client_uuid = :'uc2'::uuid),
            'uzavretý mesiac: razenie nevznikne; so správnym PIN-om dôvod closed_month, so zlým bad_pin, odpoveď rovnaká');

-- ===== 8. kiosk_unverified_list a kiosk_unverified_act
SELECT t.ulist(:'K1', t.fp('A2-karta'), NULL) AS ul1 \gset
SELECT t.ok(:'ul1'::jsonb ->> 'result' = 'ok' AND jsonb_array_length(:'ul1'::jsonb -> 'items') = 1 AND (:'ul1'::jsonb -> 'items' -> 0 ->> 'id')::uuid = (SELECT id FROM public.kiosk_offline_rejects WHERE client_uuid = :'uw'::uuid)
        AND (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(:'ul1'::jsonb -> 'items' -> 0) k) = ARRAY['can_request', 'client_time', 'code', 'direction', 'id'], 'karta A2: vidí len svoje nepotvrdené razenie, bez dôvodu odmietnutia');
SELECT t.ok((:'ul1'::jsonb -> 'items' -> 0 ->> 'can_request')::boolean AND :'ul1'::jsonb -> 'items' -> 0 ->> 'direction' = 'OUT', 'ide o žiadosť o doplnenie, smer OUT');
SELECT t.ulist(:'K1', t.fp('A3-karta'), NULL) AS ul3 \gset
SELECT t.ok(jsonb_array_length(:'ul3'::jsonb -> 'items') = 1 AND (:'ul3'::jsonb -> 'items' -> 0 ->> 'id')::uuid = (SELECT id FROM public.kiosk_offline_rejects WHERE client_uuid = :'up'::uuid), 'karta A3: vidí len svoje nepotvrdené razenie');
SELECT t.ulist(:'K1', t.fp('neznama'), NULL) ->> 'result' AS x1 \gset
SELECT t.ulist(:'K1', NULL, NULL) ->> 'result' AS x2 \gset
SELECT t.ulist(:'K1', t.fp('A2-karta'), gen_random_uuid()) ->> 'result' AS x3 \gset
SELECT t.ulist(:'K1', 'xyz', NULL) ->> 'result' AS x4 \gset
SELECT t.ulist(:'K1', NULL, gen_random_uuid()) ->> 'result' AS x5 \gset
SELECT t.ulist(:'KB', t.fp('A2-karta'), NULL) ->> 'result' AS x6 \gset
SELECT t.ok(:'x1' = 'not_valid' AND :'x2' = 'not_valid' AND :'x3' = 'not_valid' AND :'x4' = 'not_valid' AND :'x5' = 'not_valid' AND :'x6' = 'not_valid',
            'neznáma karta, bez dokladu, karta aj vstupenka spolu, zlý tvar, neznáma vstupenka a karta z inej organizácie: not_valid');
-- vstupenka z prihlásenia PIN-om (A2 má razenie z aplikácie vypnuté, PIN 482916)
SELECT t.login(:'K1', '9000002', '482916') ->> 'login_id' AS lid2 \gset
SELECT t.ulist(:'K1', NULL, :'lid2'::uuid) AS ult \gset
SELECT t.ok(:'ult'::jsonb ->> 'result' = 'ok' AND jsonb_array_length(:'ult'::jsonb -> 'items') = 1, 'vstupenka z PIN-u zobrazí tie isté nepotvrdené razenia');
SELECT t.ulist(:'K2', NULL, :'lid2'::uuid) ->> 'result' AS x7 \gset
SELECT t.ok(:'x7' = 'not_valid', 'vstupenka z iného kiosku neplatí');
UPDATE public.kiosk_logins SET expires_at = now() - interval '2 minutes' WHERE id = :'lid2'::uuid;
SELECT t.ulist(:'K1', NULL, :'lid2'::uuid) ->> 'result' AS x8 \gset
UPDATE public.kiosk_logins SET expires_at = now() - interval '5 minutes' WHERE id = :'lid2'::uuid;
SELECT t.ulist(:'K1', NULL, :'lid2'::uuid) ->> 'result' AS x9 \gset
SELECT t.ok(:'x8' = 'ok' AND :'x9' = 'not_valid', 'vstupenka platí ešte 4 minúty po vypršaní, potom nie');
UPDATE public.kiosk_logins SET expires_at = now() + interval '1 minute', used_at = now() WHERE id = :'lid2'::uuid;
SELECT t.ulist(:'K1', NULL, :'lid2'::uuid) ->> 'result' AS x10 \gset
SELECT t.ok(:'x10' = 'not_valid', 'vstupenka použitá na razenie už neplatí');
-- zahodenie
SELECT id AS rid_w FROM public.kiosk_offline_rejects WHERE client_uuid = :'uw'::uuid \gset
SELECT t.uact(:'K1', t.fp('A3-karta'), NULL, :'rid_w'::uuid, 'dismiss') ->> 'result' AS a1 \gset
SELECT t.uact(:'K1', t.fp('A2-karta'), NULL, :'rid_w'::uuid, 'oops') ->> 'result' AS a2 \gset
SELECT t.uact(:'K1', t.fp('A2-karta'), NULL, gen_random_uuid(), 'dismiss') ->> 'result' AS a3 \gset
SELECT t.ok(:'a1' = 'not_found' AND :'a2' = 'bad_request' AND :'a3' = 'not_found' AND (SELECT status = 'open' FROM public.kiosk_offline_rejects WHERE id = :'rid_w'::uuid),
            'cudzie nepotvrdené razenie, neznáma akcia a neznáme id: nič sa nezmení');
SELECT t.uact(:'K1', t.fp('A2-karta'), NULL, :'rid_w'::uuid, 'dismiss') ->> 'result' AS a4 \gset
SELECT t.uact(:'K1', t.fp('A2-karta'), NULL, :'rid_w'::uuid, 'dismiss') ->> 'result' AS a5 \gset
SELECT t.ok(:'a4' = 'ok' AND :'a5' = 'not_found' AND (SELECT status = 'dismissed' AND resolved_at IS NOT NULL FROM public.kiosk_offline_rejects WHERE id = :'rid_w'::uuid)
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.reject_dismissed' AND (details ->> 'reject_id')::uuid = :'rid_w'::uuid), 'zahodenie: raz, so záznamom v audit_log');
-- žiadosť o doplnenie z nepotvrdeného razenia
INSERT INTO public.kiosk_offline_rejects (organization_id, kiosk_id, user_id, client_uuid, direction, code, client_time, reason)
  VALUES (:'org_a', :'kid_a', :'A2', gen_random_uuid(), 'OUT', 'WORK', date_trunc('minute', now()) - interval '50 minutes', 'bad_pin') RETURNING id AS rid_r \gset
SELECT t.uact(:'K1', t.fp('A2-karta'), NULL, :'rid_r'::uuid, 'request') ->> 'result' AS q1 \gset
SELECT t.ok(:'q1' = 'ok' AND (SELECT status = 'requested' FROM public.kiosk_offline_rejects WHERE id = :'rid_r'::uuid)
        AND (SELECT count(*) = 1 FROM public.corrections WHERE user_id = :'A2' AND status = 'pending' AND direction = 'OUT' AND code = 'WORK'
              AND at_time = date_trunc('minute', now()) - interval '50 minutes' AND reason LIKE 'Zabudnuté razenie z kiosku%'),
            'žiadosť o doplnenie: vznikla čakajúca žiadosť o opravu (rozhodne vedúci), razenie je „requested“');
SELECT t.uact(:'K1', t.fp('A2-karta'), NULL, :'rid_r'::uuid, 'request') ->> 'result' AS q2 \gset
SELECT t.ok(:'q2' = 'not_found' AND (SELECT count(*) = :cor0 + 1 FROM public.corrections WHERE user_id = :'A2'), 'druhá žiadosť z toho istého razenia sa nezopakuje');
-- rovnaká žiadosť už existuje (duplicate)
INSERT INTO public.kiosk_offline_rejects (organization_id, kiosk_id, user_id, client_uuid, direction, code, client_time, reason)
  VALUES (:'org_a', :'kid_a', :'A2', gen_random_uuid(), 'OUT', 'WORK', date_trunc('minute', now()) - interval '50 minutes', 'bad_pin') RETURNING id AS rid_d \gset
SELECT t.uact(:'K1', t.fp('A2-karta'), NULL, :'rid_d'::uuid, 'request') ->> 'result' AS q3 \gset
SELECT t.ok(:'q3' = 'duplicate' AND (SELECT status = 'requested' FROM public.kiosk_offline_rejects WHERE id = :'rid_d'::uuid) AND (SELECT count(*) = :cor0 + 1 FROM public.corrections WHERE user_id = :'A2'),
            'rovnaká žiadosť už existuje: duplicate, nová sa nevloží, razenie sa uzavrie');
-- uzavretý mesiac a príliš staré razenie: žiadosť sa nedá
SELECT id AS rid_c FROM public.kiosk_offline_rejects WHERE client_uuid = :'uc1'::uuid \gset
SELECT t.uact(:'K1', t.fp('A2-karta'), NULL, :'rid_c'::uuid, 'dismiss') ->> 'result' AS q4 \gset
INSERT INTO public.kiosk_offline_rejects (organization_id, kiosk_id, user_id, client_uuid, direction, code, client_time, reason)
  VALUES (:'org_a', :'kid_a', :'A2', gen_random_uuid(), 'IN', 'WORK', now() - interval '20 days', 'bad_pin') RETURNING id AS rid_o \gset
SELECT t.ulist(:'K1', t.fp('A2-karta'), NULL) AS ul_old \gset
SELECT t.uact(:'K1', t.fp('A2-karta'), NULL, :'rid_o'::uuid, 'request') ->> 'result' AS q5 \gset
SELECT t.ok(:'q4' = 'not_found' AND :'q5' = 'bad_time' AND NOT (SELECT (i ->> 'can_request')::boolean FROM jsonb_array_elements(:'ul_old'::jsonb -> 'items') i WHERE (i ->> 'id')::uuid = :'rid_o'::uuid),
            'cudzie nepotvrdené razenie sa nedá zahodiť; staršie ako 14 dní: can_request = false a žiadosť sa odmietne');
INSERT INTO public.kiosk_offline_rejects (organization_id, kiosk_id, user_id, client_uuid, direction, code, client_time, reason)
  VALUES (:'org_a', :'kid_a', :'A5', gen_random_uuid(), 'IN', 'WORK', :'ct5', 'closed_month') RETURNING id AS rid_cm \gset
SELECT t.ok(true, 'príprava A5');
SELECT t.tap(:'K1', t.fp('A5-karta')) ->> 'claim_code' AS cl_a5 \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_assign(:'cl_a5', :'A5') AS card_a5 \gset
RESET ROLE;
SELECT t.ulist(:'K1', t.fp('A5-karta'), NULL) AS ul5 \gset
SELECT t.uact(:'K1', t.fp('A5-karta'), NULL, :'rid_cm'::uuid, 'request') ->> 'result' AS q6 \gset
SELECT t.ok(:'q6' = 'closed_month' AND (SELECT status = 'open' FROM public.kiosk_offline_rejects WHERE id = :'rid_cm'::uuid)
        AND NOT (SELECT (i ->> 'can_request')::boolean FROM jsonb_array_elements(:'ul5'::jsonb -> 'items') i WHERE (i ->> 'id')::uuid = :'rid_cm'::uuid), 'uzavretý mesiac: žiadosť sa odmietne a can_request je false');

-- ===== 9. kiosk_forgot_request (zabudnuté razenie zadané na kiosku)
SELECT date_trunc('minute', now()) - interval '3 hours' AS tf1 \gset
SELECT t.forgot(:'K1', t.fp('A2-karta'), NULL, 'WORK', 'IN', :'tf1') ->> 'result' AS f1 \gset
SELECT t.ok(:'f1' = 'ok' AND (SELECT count(*) = 1 FROM public.corrections WHERE user_id = :'A2' AND status = 'pending' AND direction = 'IN' AND code = 'WORK' AND at_time = :'tf1'::timestamptz
              AND reason = 'Zabudnuté razenie zadané na kiosku')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.forgot_requested' AND actor = :'A2' AND details = '{"via": "kiosk"}'::jsonb), 'zabudnuté razenie: čakajúca žiadosť o opravu a záznam v audit_log');
SELECT t.forgot(:'K1', t.fp('A2-karta'), NULL, 'WORK', 'IN', :'tf1') ->> 'result' AS f2 \gset
SELECT t.ok(:'f2' = 'duplicate' AND (SELECT count(*) = :cor0 + 2 FROM public.corrections WHERE user_id = :'A2'), 'rovnaká žiadosť sa nezopakuje');
SELECT t.forgot(:'K1', t.fp('A2-karta'), NULL, 'NOPE', 'IN', now() - interval '1 hour') ->> 'result' AS f3 \gset
SELECT t.forgot(:'K1', t.fp('A2-karta'), NULL, 'WORK', 'X', now() - interval '1 hour') ->> 'result' AS f4 \gset
SELECT t.forgot(:'K1', t.fp('A2-karta'), NULL, 'WORK', 'IN', now() - interval '15 days') ->> 'result' AS f5 \gset
SELECT t.forgot(:'K1', t.fp('A2-karta'), NULL, 'WORK', 'IN', now() + interval '11 minutes') ->> 'result' AS f6 \gset
SELECT t.forgot(:'K1', t.fp('A5-karta'), NULL, 'WORK', 'IN', :'ct5') ->> 'result' AS f7 \gset
SELECT t.forgot(:'K1', t.fp('neznama'), NULL, 'WORK', 'IN', now() - interval '1 hour') ->> 'result' AS f8 \gset
SELECT t.forgot(:'K1', t.fp('A2-karta'), NULL, NULL, 'IN', now() - interval '1 hour') ->> 'result' AS f9 \gset
SELECT t.forgot(:'K1', t.fp('A2-karta'), NULL, 'WORK', 'IN', NULL) ->> 'result' AS f10 \gset
SELECT t.ok(:'f3' = 'bad_code' AND :'f4' = 'bad_request' AND :'f5' = 'bad_time' AND :'f6' = 'bad_time' AND :'f7' = 'closed_month' AND :'f8' = 'not_valid' AND :'f9' = 'bad_request' AND :'f10' = 'bad_request'
        AND (SELECT count(*) = :cor0 + 2 FROM public.corrections WHERE user_id = :'A2') AND NOT EXISTS (SELECT 1 FROM public.corrections WHERE user_id = :'A5'),
            'zlý kód, smer, čas (14 dní dozadu, 10 minút dopredu), uzavretý mesiac, neznáma karta: odmietnuté a nič sa nevloží');
-- vstupenka z PIN-u (A4 je zamknutý online, ale A2 sa prihlási)
SELECT t.login(:'K1', '9000002', '482916') ->> 'login_id' AS lid3 \gset
SELECT t.forgot(:'K1', NULL, :'lid3'::uuid, 'WORK', 'OUT', :'tf1'::timestamptz + interval '1 hour') ->> 'result' AS f11 \gset
SELECT t.forgot(:'K2', NULL, :'lid3'::uuid, 'WORK', 'OUT', :'tf1'::timestamptz + interval '2 hours') ->> 'result' AS f12 \gset
SELECT t.ok(:'f11' = 'ok' AND :'f12' = 'not_valid' AND (SELECT used_at IS NULL FROM public.kiosk_logins WHERE id = :'lid3'::uuid), 'vstupenka z PIN-u stačí aj na zabudnuté razenie (a ostáva nepoužitá na razenie); iný kiosk ju neprijme');
-- limit 20 čakajúcich žiadostí
INSERT INTO public.corrections (user_id, code, direction, at_time, reason, status)
  SELECT :'A2', 'WORK', 'IN', date_trunc('minute', now()) - (n || ' days')::interval - interval '9 hours', 'test limit', 'pending' FROM generate_series(1, 20 - (SELECT count(*) FROM public.corrections WHERE user_id = :'A2' AND status = 'pending')::int) n;
SELECT t.forgot(:'K1', t.fp('A2-karta'), NULL, 'WORK', 'OUT', now() - interval '30 minutes') ->> 'result' AS f13 \gset
SELECT t.ok(:'f13' = 'too_many' AND (SELECT count(*) = 20 FROM public.corrections WHERE user_id = :'A2' AND status = 'pending'), 'viac ako 20 čakajúcich žiadostí kiosk neprijme (too_many)');
DELETE FROM public.corrections WHERE user_id = :'A2' AND reason = 'test limit';
-- schválenie vedúcim: z žiadosti vznikne razenie
SELECT id AS cid FROM public.corrections WHERE user_id = :'A2' AND at_time = :'tf1'::timestamptz AND status = 'pending' \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.decide_correction(:'cid'::uuid, true);
RESET ROLE;
SELECT t.ok((SELECT status = 'approved' FROM public.corrections WHERE id = :'cid'::uuid)
        AND (SELECT count(*) = 1 FROM public.punches WHERE user_id = :'A2' AND source = 'correction' AND client_time = :'tf1'::timestamptz AND direction = 'IN')
        AND org_transfer.chain_problems_live(ARRAY[:'A2']::uuid[]) = 0, 'vedúci žiadosť schváli cez decide_correction: vznikne razenie (zdroj correction) a reťaz drží');
SELECT t.forgot(:'K1', t.fp('A2-karta'), NULL, 'WORK', 'IN', :'tf1') ->> 'result' AS f14 \gset
SELECT t.ok(:'f14' = 'duplicate', 'schválená žiadosť sa tiež nezopakuje');
DELETE FROM public.month_closures WHERE user_id = :'A5';

-- ===== 10. prenos organizácie
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos pozná všetky tabuľky a stĺpce: ' || array_to_string(org_transfer.uncovered_tables() || org_transfer.import_unclassified(), ', '));
SELECT t.ok((SELECT count(*) = 31 AND count(DISTINCT ord) = 31 FROM org_transfer.spec())
        AND (SELECT v FROM t.stav28 WHERE k = 'spec27') = (SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s WHERE s.ord <= 30), 'spec() má pôvodných 30 riadkov a jeden nový');
SELECT t.ok((SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.kiosk_offline_rejects') > (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.profiles')
        AND (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.kiosk_offline_rejects') > (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.kiosks'), 'nová tabuľka sa vkladá po profiloch a kioskoch');
SELECT t.ok((SELECT v FROM t.stav28 WHERE k = 'refs27') = (SELECT md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r WHERE r.rel <> 'public.kiosk_offline_rejects')
        AND (SELECT count(*) = 5 FROM org_transfer.import_refs() r WHERE r.rel = 'public.kiosk_offline_rejects'), 'import_refs() má pôvodné riadky a päť nových');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT (public.org_export_begin(false)) ->> 'transfer_id' AS tid \gset
RESET ROLE;
SELECT t.ok(org_transfer.drift(:'org_a', (SELECT drift_fp FROM org_transfer.transfers WHERE id = :'tid'::uuid)) = '{}'::jsonb, 'hneď po exporte nie sú hlásené žiadne zmeny');
SELECT pg_sleep(1.1);
SELECT t.opp(:'K1', '9000002', '000019', 'WORK', 'IN', gen_random_uuid(), now() - interval '1 minute') ->> 'result' AS e1 \gset
SELECT org_transfer.drift(:'org_a', (SELECT drift_fp FROM org_transfer.transfers WHERE id = :'tid'::uuid)) AS drift1 \gset
SELECT t.ok(:'drift1'::jsonb ? 'public.kiosk_offline_rejects' AND NOT :'drift1'::jsonb ? 'public.kiosk_pins' AND NOT :'drift1'::jsonb ? 'public.kiosks', 'nové nepotvrdené razenie je zmena údajov od exportu; samotné počítadlo zlých PIN-ov a kontakt kiosku nie');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.org_export_page(:'tid'::uuid, 'public.kiosk_offline_rejects', 0, 100) AS pg1 \gset
RESET ROLE;
SELECT t.ok(jsonb_array_length((:'pg1'::jsonb ->> 'rows')::jsonb) >= 5 AND NOT ((:'pg1'::jsonb ->> 'rows')::text ~ '(482916|000019|9000002)'), 'export stránkuje nepotvrdené razenia (bez PIN-u a osobného čísla)');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.org_transfer_cancel();
RESET ROLE;

-- ===== 11. na konci: reťaze razení v poriadku, kiosk_pin_failed nikde nenarástlo kvôli offline pokusom, nič iné sa nezmenilo
SELECT t.ok(org_transfer.chain_problems_live(ARRAY[:'A2', :'A3', :'A4', :'A5', :'B2']::uuid[]) = 0, 'hash reťaze razení sú bez chyby');
SELECT t.ok((SELECT count(*) = 0 FROM public.audit_log WHERE action = 'kiosk.pin_failed' AND target = :'kid_b'), 'offline pokusy nezapísali kioskové chybné prihlásenia');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav28 s WHERE s.k LIKE 'def:%'
              AND s.v IS DISTINCT FROM (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'existujúce funkcie sú na konci stále presne pôvodné');
