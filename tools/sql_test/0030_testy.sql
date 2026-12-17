-- Testy migrácie 0030 (deaktivácia účtu zamestnanca); spúšťa sa až po nej (tools/sql_test/0030.sh).
-- Zlyhanie ukončí test chybou "TEST ZLYHAL". Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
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
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset

-- Pomocné volania. t.sw / t.sm: ako prihlásený používateľ `who` (role authenticated; NULL = bez identity). Ostatné: kiosk (anon) alebo serverová funkcia (service_role).
CREATE FUNCTION t.sw(who uuid, target uuid, act boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', coalesce(who::text, ''), true); SET LOCAL ROLE authenticated; RETURN public.employee_set_active(target, act); END $$;
CREATE FUNCTION t.sm(who uuid, target uuid) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', coalesce(who::text, ''), true); SET LOCAL ROLE authenticated; RETURN public.employee_active_summary(target); END $$;
CREATE FUNCTION t.il(who uuid) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', coalesce(who::text, ''), true); SET LOCAL ROLE authenticated; RETURN public.employee_inactive_list(); END $$;
CREATE FUNCTION t.kp(k text, fp text, code text, dir text, cu uuid, ct timestamptz) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_punch(k, fp, code, dir, cu, ct); END $$;
CREATE FUNCTION t.ksync(k text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_sync(k); END $$;
CREATE FUNCTION t.opp(k text, sap text, pin text, code text, dir text, cu uuid, ct timestamptz) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN SET LOCAL ROLE service_role; RETURN public.kiosk_offline_pin_punch(k, sap, pin, code, dir, cu, ct); END $$;
CREATE FUNCTION t.ulist(k text, fp text, lid uuid) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_unverified_list(k, fp, lid); END $$;
CREATE FUNCTION t.forgot(k text, fp text, lid uuid, code text, dir text, at_t timestamptz) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_forgot_request(k, fp, lid, code, dir, at_t); END $$;
-- Razenie z aplikácie ako prihlásený zamestnanec (RLS: vlastné razenie, zdroj terminal).
CREATE FUNCTION t.appins(who uuid, cu uuid, ct timestamptz) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE pid bigint;
BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated;
  INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (cu, who, 'WORK', 'IN', ct, 'terminal') RETURNING id INTO pid; RETURN pid; END $$;
CREATE FUNCTION t.decide(who uuid, cid uuid) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; PERFORM public.decide_correction(cid, true); END $$;
-- Počet riadkov, ktoré odkazujú na identifikátor (v ktoromkoľvek stĺpci typu uuid v schémach public a auth); audit sa nepočíta.
CREATE FUNCTION t.refs(uid uuid) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE c record; n bigint; total bigint := 0;
BEGIN
  FOR c IN SELECT table_schema AS s, table_name AS tn, column_name AS cn FROM information_schema.columns
            WHERE table_schema IN ('public', 'auth') AND data_type = 'uuid'
              AND (table_schema, table_name) IN (SELECT table_schema, table_name FROM information_schema.tables WHERE table_type = 'BASE TABLE')
              AND NOT (table_schema = 'public' AND table_name = 'audit_log') LOOP
    EXECUTE format('SELECT count(*) FROM %I.%I WHERE %I = $1', c.s, c.tn, c.cn) INTO n USING uid;
    total := total + n;
  END LOOP;
  RETURN total;
END $$;
-- Dôvody zamietnutia (zoradené) podľa zhrnutia pre správcu A1.
CREATE FUNCTION t.reasons(target uuid) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(r, ',' ORDER BY r), '') FROM jsonb_array_elements_text(t.sm('a1000000-0000-4000-8000-000000000001', target) -> 'reasons') r $$;

-- ===== 1. štruktúra a práva
SELECT t.ok(EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deactivated_at' AND data_type = 'timestamp with time zone' AND is_nullable = 'YES'),
            'stĺpec profiles.deactivated_at existuje (nullable timestamptz)');
SELECT t.ok(NOT has_column_privilege('authenticated', 'public.profiles', 'deactivated_at', 'SELECT') AND NOT has_column_privilege('authenticated', 'public.profiles', 'deactivated_at', 'UPDATE')
        AND NOT has_column_privilege('anon', 'public.profiles', 'deactivated_at', 'SELECT') AND NOT has_column_privilege('anon', 'public.profiles', 'deactivated_at', 'UPDATE'),
            'klient nemá k stĺpcu právo čítať ani meniť (rovnako ako ku ostatným stĺpcom mimo zoznamu z migrácie 0004)');
SELECT t.ok((SELECT count(*) = 5 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('employee_set_active', 'employee_active_summary', 'employee_inactive_list', 'employee_active_check', 'punches_active_guard')),
            'päť nových funkcií existuje');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('employee_set_active', 'employee_active_summary', 'employee_inactive_list', 'employee_active_check', 'punches_active_guard')
                          AND (NOT p.prosecdef OR p.proconfig IS NULL)), 'nové funkcie sú SECURITY DEFINER s pevným search_path');
SELECT t.ok(has_function_privilege('authenticated', 'public.employee_set_active(uuid, boolean)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.employee_active_summary(uuid)', 'EXECUTE')
        AND has_function_privilege('authenticated', 'public.employee_inactive_list()', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.employee_set_active(uuid, boolean)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.employee_active_summary(uuid)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.employee_inactive_list()', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.employee_active_check(uuid, boolean)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.punches_active_guard()', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.employee_active_check(uuid, boolean)', 'EXECUTE'),
            'práva: správcovské funkcie len pre prihlásených, kontrola a spúšťač nikomu z klientov, nič pre anon');
SELECT t.ok((SELECT string_agg(g.tgname, ',' ORDER BY g.tgname) FROM pg_trigger g WHERE g.tgrelid = 'public.punches'::regclass AND NOT g.tgisinternal AND (g.tgtype & 2) = 2 AND (g.tgtype & 4) = 4)
            = 'a_punches_transfer_lock,b_punches_active_guard,punches_chain', 'spúšťače BEFORE INSERT na razeniach: zámok prenosu, nová záchytná sieť, hash reťaz (v tomto poradí)');
SET ROLE anon;
SELECT t.must_fail('SELECT public.employee_set_active(''a6000000-0000-4000-8000-000000000006'', false)', 'permission denied%');
SELECT t.must_fail('SELECT public.employee_active_summary(''a6000000-0000-4000-8000-000000000006'')', 'permission denied%');
SELECT t.must_fail('SELECT public.employee_inactive_list()', 'permission denied%');
RESET ROLE;
SET ROLE authenticated;
SELECT t.must_fail('SELECT public.employee_active_check(''a6000000-0000-4000-8000-000000000006'', false)', 'permission denied%');
SELECT t.must_fail('SELECT public.punches_active_guard()', 'permission denied%');
SELECT t.must_fail('SELECT deactivated_at FROM public.profiles', 'permission denied%');
SELECT t.must_fail('UPDATE public.profiles SET deactivated_at = now()', 'permission denied%');
SELECT t.must_fail('INSERT INTO public.profiles (id, deactivated_at) VALUES (gen_random_uuid(), now())', 'new row violates row-level security%');
RESET ROLE;

-- ===== 2. kto smie volať
SELECT t.must_fail('SELECT t.sw(NULL, ''a6000000-0000-4000-8000-000000000006'', false)', 'Prihlásenie je potrebné%');
SELECT t.must_fail('SELECT t.sm(NULL, ''a6000000-0000-4000-8000-000000000006'')', 'Prihlásenie je potrebné%');
SELECT t.must_fail('SELECT t.il(NULL)', 'Prihlásenie je potrebné%');
SELECT t.must_fail('SELECT t.sw(''a2000000-0000-4000-8000-000000000002'', ''a6000000-0000-4000-8000-000000000006'', false)', 'Nemáte oprávnenie%');
SELECT t.must_fail('SELECT t.sm(''a2000000-0000-4000-8000-000000000002'', ''a6000000-0000-4000-8000-000000000006'')', 'Nemáte oprávnenie%');
SELECT t.must_fail('SELECT t.il(''a2000000-0000-4000-8000-000000000002'')', 'Nemáte oprávnenie%');
SELECT t.must_fail('SELECT t.sw(''b1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'', false)', 'Zamestnanec neexistuje%');
SELECT t.must_fail('SELECT t.sm(''b1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'')', 'Zamestnanec neexistuje%');
SELECT t.must_fail('SELECT t.sw(''a1000000-0000-4000-8000-000000000001'', ''b3000000-0000-4000-8000-000000000003'', false)', 'Zamestnanec neexistuje%');
SELECT t.must_fail('SELECT t.sw(''a1000000-0000-4000-8000-000000000001'', NULL, false)', 'Zamestnanec neexistuje%');
SELECT t.must_fail('SELECT t.sw(''a1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'', NULL)', 'Neplatná požiadavka%');
SELECT t.ok(t.err('SELECT t.sw(''a1000000-0000-4000-8000-000000000001'', ''b3000000-0000-4000-8000-000000000003'', false)') = t.err('SELECT t.sw(''a1000000-0000-4000-8000-000000000001'', gen_random_uuid(), false)'),
            'cudzia organizácia a neexistujúci účet dávajú rovnakú odpoveď');
SELECT t.ok((SELECT count(*) = 0 FROM public.profiles WHERE deactivated_at IS NOT NULL) AND (SELECT count(*) = 0 FROM public.audit_log WHERE action LIKE 'employee.%activated'), 'po zamietnutých pokusoch nie je nikto neaktívny a audit je prázdny');

-- ===== 3. dôvody zamietnutia a zhrnutie
SELECT t.ok(t.sm(:'A1', :'A6') = '{"active": true, "allowed": true, "reasons": [], "counts": {"team": 0, "pending_corrections": 0, "cards": 1}}'::jsonb, 'zhrnutie A6: aktívny, dá sa deaktivovať, 1 karta');
SELECT t.ok(t.reasons(:'A9') = 'admin_role' AND t.reasons(:'A1') = 'admin_role,self', 'dôvody: A9 rola správcu, A1 vlastný účet a správca');
SELECT t.must_fail('SELECT t.sw(''a1000000-0000-4000-8000-000000000001'', ''a1000000-0000-4000-8000-000000000001'', false)', 'Zmena sa nedá urobiť (dôvody: %self%');
SELECT t.must_fail('SELECT t.sw(''a1000000-0000-4000-8000-000000000001'', ''a9000000-0000-4000-8000-000000000009'', false)', 'Zmena sa nedá urobiť (dôvody: %admin_role%');
SELECT t.must_fail('SELECT t.sw(''a9000000-0000-4000-8000-000000000009'', ''a1000000-0000-4000-8000-000000000001'', false)', 'Zmena sa nedá urobiť (dôvody: %admin_role%');
SELECT t.sw(:'A1', :'A9', true) ->> 'changed' AS ch9 \gset
SELECT t.ok(:'ch9' = 'false', 'aktivovať aktívneho správcu je bez zmeny (nikdy neprekáža)');
SELECT t.ok((SELECT count(*) = 0 FROM public.profiles WHERE deactivated_at IS NOT NULL), 'správcovia ostali aktívni');
-- prebiehajúci prenos organizácie
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT (public.org_export_begin(false)) ->> 'transfer_id' AS tid \gset
RESET ROLE;
SELECT t.ok(t.reasons(:'A6') = 'transfer_active', 'počas prenosu: dôvod transfer_active');
SELECT t.must_fail('SELECT t.sw(''a1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'', false)', 'Zmena sa nedá urobiť (dôvody: %transfer_active%');
SELECT t.must_fail('SELECT t.sw(''a1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'', true)', 'Zmena sa nedá urobiť (dôvody: %transfer_active%');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.org_transfer_cancel();
RESET ROLE;
SELECT t.ok(t.reasons(:'A6') = '', 'po zrušení prenosu je zmena znova možná');

-- ===== 4. pred deaktiváciou A6 funguje všetko (kartou, PIN-om, PIN-om bez siete, zoznam kariet)
SELECT gen_random_uuid() AS cu1 \gset
SELECT gen_random_uuid() AS cu2 \gset
SELECT t.kp(:'K1', t.fp('A6-karta'), 'WORK', 'IN', :'cu1', now() - interval '3 minutes') ->> 'result' AS kp0 \gset
SELECT t.opp(:'K1', '9000006', '507318', 'WORK', 'OUT', :'cu2', now() - interval '2 minutes') ->> 'result' AS op0 \gset
SELECT t.reset_kiosks();
SELECT t.login(:'K1', '9000006', '507318') AS lg0 \gset
SELECT :'lg0'::jsonb ->> 'login_id' AS lid1 \gset
SELECT t.ok(:'kp0' = 'ok' AND :'op0' = 'accepted' AND (:'lg0'::jsonb ->> 'result') = 'ok'
        AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'cu1') AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'cu2')
        AND t.ksync(:'K1') -> 'cards' @> '[{"sap_id": "9000006"}]'::jsonb,
            'pred deaktiváciou: karta, PIN bez siete, PIN online aj zoznam kariet fungujú');
SELECT count(*) AS pun6_pred FROM public.punches WHERE user_id = :'A6' \gset

-- ===== 5. deaktivácia A6
SELECT t.sw(:'A1', :'A6', false) AS d1 \gset
SELECT t.ok((:'d1'::jsonb ->> 'active') = 'false' AND (:'d1'::jsonb ->> 'changed') = 'true', 'deaktivácia A6 vrátila active = false, changed = true');
SELECT deactivated_at AS dt FROM public.profiles WHERE id = :'A6' \gset
SELECT t.ok(:'dt' IS NOT NULL AND :'dt'::timestamptz <= now() AND :'dt'::timestamptz > now() - interval '1 minute', 'okamih deaktivácie je teraz');
SELECT t.ok((SELECT banned_until > now() + interval '50 years' FROM auth.users WHERE id = :'A6') AND (SELECT banned_until IS NULL FROM auth.users WHERE id = :'A7')
        AND (SELECT count(*) = 0 FROM auth.sessions WHERE user_id = :'A6') AND (SELECT count(*) = 1 FROM auth.sessions WHERE user_id = :'A7'),
            'prihlasovací účet A6 má zákaz a relácie sú zrušené; cudzie účty a relácie sa nezmenili');
SELECT t.ok((SELECT count(*) = 1 FROM public.audit_log WHERE action = 'employee.deactivated' AND target = :'A6' AND actor = :'A1' AND details = '{}'::jsonb), 'v audite je jeden záznam employee.deactivated (len identifikátor)');
SELECT t.sw(:'A1', :'A6', false) ->> 'changed' AS ch6b \gset
SELECT t.ok(:'ch6b' = 'false' AND (SELECT deactivated_at = :'dt'::timestamptz FROM public.profiles WHERE id = :'A6')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'employee.deactivated'), 'opakovaná deaktivácia nič nemení, okamih ostáva a audit sa nezdvojí');
SELECT t.ok(EXISTS (SELECT 1 FROM public.profiles WHERE id = :'A6') AND EXISTS (SELECT 1 FROM public.employee_cards WHERE user_id = :'A6' AND status = 'active')
        AND EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A6') AND (SELECT count(*) FROM public.punches WHERE user_id = :'A6') = :pun6_pred,
            'deaktivovaný zamestnanec zostal celý: profil, karta, PIN aj razenia');
SELECT t.ok(t.il(:'A1') = jsonb_build_array(jsonb_build_object('id', :'A6', 'since', to_char(:'dt'::timestamptz AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))), 'zoznam neaktívnych obsahuje presne A6');
SELECT t.ok(t.il(:'B1') = '[]'::jsonb, 'správca organizácie B vidí prázdny zoznam');
SELECT t.ok(t.sm(:'A1', :'A6') -> 'active' = 'false'::jsonb AND (t.sm(:'A1', :'A6') ->> 'allowed')::boolean, 'zhrnutie: A6 je neaktívny a dá sa znova aktivovať');

-- ===== 6. po deaktivácii: kiosk
SELECT gen_random_uuid() AS cu3 \gset
SELECT gen_random_uuid() AS cu4 \gset
SELECT t.kp(:'K1', t.fp('A6-karta'), 'WORK', 'IN', :'cu3', now()) ->> 'result' AS kp1 \gset
SELECT t.kp(:'K1', t.fp('A6-karta'), 'WORK', 'IN', :'cu4', :'dt'::timestamptz - interval '1 minute') ->> 'result' AS kp2 \gset
SELECT t.ok(:'kp1' = 'card_not_valid' AND NOT EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'cu3')
        AND EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'kiosk.punch_rejected' AND details ->> 'client_uuid' = :'cu3'), 'karta neaktívneho po deaktivácii: card_not_valid, razenie sa nezapíše, odmietnutie je v audite');
SELECT t.ok(:'kp2' = 'ok' AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'cu4' AND user_id = :'A6'), 'razenie s časom PRED deaktiváciou (neskoro doručené z fronty kiosku) sa prijme');
SELECT t.ok(NOT (t.ksync(:'K1') -> 'cards' @> '[{"sap_id": "9000006"}]'::jsonb) AND (t.ksync(:'K1') -> 'cards' @> '[{"sap_id": "9000002"}]'::jsonb), 'zoznam kariet pre offline: neaktívny v ňom nie je, ostatní áno');
SELECT t.reset_kiosks();
SELECT t.login(:'K1', '9000006', '507318') AS lg1 \gset
SELECT t.login(:'K1', '9000099', '507318') AS lg_unk \gset
SELECT t.ok(:'lg1'::jsonb = '{"result": "bad_login"}'::jsonb AND :'lg1'::jsonb = :'lg_unk'::jsonb, 'prihlásenie PIN-om neaktívneho: rovnaká odpoveď ako pri neznámom zamestnancovi');
SELECT gen_random_uuid() AS cu5 \gset
SELECT t.lpunch(:'K1', :'lid1'::uuid, 'WORK', 'IN', :'cu5') ->> 'result' AS lp1 \gset
SELECT t.ok(:'lp1' = 'not_valid' AND NOT EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'cu5'), 'platná vstupenka z prihlásenia pred deaktiváciou razenie nezapíše');
SELECT gen_random_uuid() AS cu6 \gset
SELECT gen_random_uuid() AS cu7 \gset
SELECT t.opp(:'K1', '9000006', '507318', 'WORK', 'IN', :'cu6', now()) AS op1 \gset
SELECT t.opp(:'K1', '9000006', '507318', 'WORK', 'IN', :'cu7', :'dt'::timestamptz - interval '2 minutes') AS op2 \gset
SELECT t.ok(:'op1'::jsonb = '{"result": "accepted"}'::jsonb AND :'op2'::jsonb = :'op1'::jsonb, 'PIN bez siete: rovnaká odpoveď (accepted) pred aj po času deaktivácie');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'cu6') AND EXISTS (SELECT 1 FROM public.kiosk_offline_rejects WHERE client_uuid = :'cu6' AND reason = 'not_allowed' AND user_id = :'A6'),
            'PIN bez siete po deaktivácii: razenie sa nezapíše, odmietnutie dôvodom not_allowed');
SELECT t.ok(EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'cu7' AND user_id = :'A6') AND NOT EXISTS (SELECT 1 FROM public.kiosk_offline_rejects WHERE client_uuid = :'cu7'),
            'PIN bez siete: razenie s časom pred deaktiváciou sa prijme');
SELECT t.ulist(:'K1', t.fp('A6-karta'), NULL) AS ul1 \gset
SELECT t.ulist(:'K1', t.fp('nikto-taku-nema'), NULL) AS ul2 \gset
SELECT t.ok(:'ul1'::jsonb = :'ul2'::jsonb, 'zoznam nepotvrdených pre kartu neaktívneho: rovnaká odpoveď ako pre neznámu kartu');
SELECT count(*) AS cor_pred FROM public.corrections WHERE user_id = :'A6' \gset
SELECT t.forgot(:'K1', t.fp('A6-karta'), NULL, 'WORK', 'IN', now() - interval '10 minutes') AS fg1 \gset
SELECT t.forgot(:'K1', t.fp('nikto-taku-nema'), NULL, 'WORK', 'IN', now() - interval '10 minutes') AS fg2 \gset
SELECT t.ok(:'fg1'::jsonb = :'fg2'::jsonb AND (SELECT count(*) FROM public.corrections WHERE user_id = :'A6') = :cor_pred, 'zabudnuté razenie z karty neaktívneho: rovnaká odpoveď ako pre neznámu kartu a nič sa nezapíše');

-- ===== 7. po deaktivácii: aplikácia a schvaľovanie opráv (záchytná sieť v databáze)
SELECT gen_random_uuid() AS cu8 \gset
SELECT gen_random_uuid() AS cu9 \gset
SELECT t.must_fail('SELECT t.appins(''a6000000-0000-4000-8000-000000000006'', ''' || :'cu8' || ''', now())', 'Účet zamestnanca je neaktívny%');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'cu8'), 'razenie z aplikácie neaktívneho s časom po deaktivácii sa nezapíše');
SELECT t.appins(:'A6', :'cu9', :'dt'::timestamptz - interval '1 hour') AS pid9 \gset
SELECT t.ok(:'pid9'::bigint > 0 AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'cu9'), 'razenie z aplikácie s časom pred deaktiváciou (fronta v zariadení) sa prijme');
SELECT gen_random_uuid() AS cu10 \gset
SELECT t.must_fail('INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (''' || :'cu10' || ''', ''' || :'A6' || ''', ''WORK'', ''IN'', now(), ''terminal'')', 'Účet zamestnanca je neaktívny%');
INSERT INTO public.corrections (id, user_id, code, direction, at_time, reason) VALUES
  ('c0000000-0000-4000-8000-0000000000a1', :'A6', 'WORK', 'IN', now() + interval '1 minute', 'oprava po deaktivácii'),
  ('c0000000-0000-4000-8000-0000000000a2', :'A6', 'WORK', 'OUT', :'dt'::timestamptz - interval '3 hours', 'oprava pred deaktiváciou');
SELECT t.must_fail('SELECT t.decide(''a1000000-0000-4000-8000-000000000001'', ''c0000000-0000-4000-8000-0000000000a1'')', 'Účet zamestnanca je neaktívny%');
SELECT t.ok((SELECT status = 'pending' FROM public.corrections WHERE id = 'c0000000-0000-4000-8000-0000000000a1'), 'schválenie opravy po deaktivácii zlyhá a oprava ostane čakajúca');
SELECT t.decide(:'A1', 'c0000000-0000-4000-8000-0000000000a2');
SELECT t.ok((SELECT status = 'approved' FROM public.corrections WHERE id = 'c0000000-0000-4000-8000-0000000000a2') AND EXISTS (SELECT 1 FROM public.punches WHERE user_id = :'A6' AND source = 'correction'),
            'schválenie opravy za obdobie pred deaktiváciou prejde a vznikne razenie');

-- ===== 8. aktivácia A6 (vratnosť)
SELECT t.sw(:'A1', :'A6', true) AS r1 \gset
SELECT t.ok((:'r1'::jsonb ->> 'active') = 'true' AND (:'r1'::jsonb ->> 'changed') = 'true' AND (SELECT deactivated_at IS NULL FROM public.profiles WHERE id = :'A6')
        AND (SELECT banned_until IS NULL FROM auth.users WHERE id = :'A6') AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'employee.reactivated' AND target = :'A6' AND actor = :'A1' AND details = '{}'::jsonb),
            'aktivácia A6: príznak aj zákaz prihlásenia zrušené, audit employee.reactivated');
SELECT t.sw(:'A1', :'A6', true) ->> 'changed' AS ch6c \gset
SELECT t.ok(:'ch6c' = 'false' AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'employee.reactivated') AND t.il(:'A1') = '[]'::jsonb, 'opakovaná aktivácia nič nemení; zoznam neaktívnych je prázdny');
SELECT gen_random_uuid() AS cu11 \gset
SELECT gen_random_uuid() AS cu12 \gset
SELECT t.reset_kiosks();
SELECT t.kp(:'K1', t.fp('A6-karta'), 'WORK', 'IN', :'cu11', now()) ->> 'result' AS kp3 \gset
SELECT t.login(:'K1', '9000006', '507318') ->> 'result' AS lg2 \gset
SELECT t.appins(:'A6', :'cu12', now()) AS ai2 \gset
SELECT t.ok(:'kp3' = 'ok' AND :'lg2' = 'ok' AND :'ai2'::bigint > 0 AND t.ksync(:'K1') -> 'cards' @> '[{"sap_id": "9000006"}]'::jsonb, 'po aktivácii znova funguje karta, PIN, razenie z aplikácie aj zoznam kariet');
-- ručne nastavený zákaz u aktívneho sa aktiváciou nemení; po deaktivácii sa prepíše a aktivácia ho zruší
UPDATE auth.users SET banned_until = now() + interval '10 days' WHERE id = :'A8';
SELECT banned_until AS ban8 FROM auth.users WHERE id = :'A8' \gset
SELECT t.sw(:'A1', :'A8', true) ->> 'changed' AS ch8 \gset
SELECT t.ok(:'ch8' = 'false' AND (SELECT banned_until = :'ban8'::timestamptz FROM auth.users WHERE id = :'A8'), 'aktivácia aktívneho nezmení ručne nastavený zákaz');
SELECT t.sw(:'A1', :'A8', false) AS d8 \gset
SELECT t.ok((SELECT banned_until > now() + interval '50 years' FROM auth.users WHERE id = :'A8'), 'deaktivácia nastaví dlhý zákaz');
SELECT t.sw(:'A1', :'A8', true) AS r8 \gset
SELECT t.ok((SELECT banned_until IS NULL AND true FROM auth.users WHERE id = :'A8') AND (SELECT deactivated_at IS NULL FROM public.profiles WHERE id = :'A8'), 'aktivácia zruší dlhý zákaz');
-- ručne nastavený veľmi dlhý zákaz neaktívneho účtu (nie je deaktivovaný migráciou): návrat ho nesmie zrušiť
UPDATE auth.users SET banned_until = now() + interval '60 years' WHERE id = :'A9';

-- ===== 9. atomicita: keď zlyhá zrušenie relácií, nezmení sa nič
CREATE FUNCTION t.zlyhaj() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'TEST: simulovaná chyba pri rušení relácie'; END $$;
CREATE TRIGGER t_zlyhaj BEFORE DELETE ON auth.sessions FOR EACH ROW EXECUTE FUNCTION t.zlyhaj();
SELECT count(*) AS aud_pred FROM public.audit_log WHERE action = 'employee.deactivated' \gset
SELECT t.must_fail('SELECT t.sw(''a1000000-0000-4000-8000-000000000001'', ''a7000000-0000-4000-8000-000000000007'', false)', 'TEST: simulovaná chyba%');
SELECT t.ok((SELECT deactivated_at IS NULL FROM public.profiles WHERE id = :'A7') AND (SELECT banned_until IS NULL FROM auth.users WHERE id = :'A7') AND (SELECT count(*) = 1 FROM auth.sessions WHERE user_id = :'A7')
        AND (SELECT count(*) = :aud_pred FROM public.audit_log WHERE action = 'employee.deactivated'), 'po zlyhaní posledného kroku ostal A7 aktívny, bez zákazu, s reláciou a bez záznamu v audite');
DROP TRIGGER t_zlyhaj ON auth.sessions;

-- ===== 10. spolupráca so zmazaním účtu (migrácia 0029): neaktívny účet bez razení sa dá zmazať
SELECT t.sw(:'A1', :'A10', false) AS d10 \gset
SELECT t.ok((SELECT deactivated_at IS NOT NULL FROM public.profiles WHERE id = :'A10'), 'príprava: A10 je neaktívny');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.employee_delete(:'A10', '9000010') ->> 'deleted' AS del10 \gset
RESET ROLE;
SELECT t.ok(:'del10' = 'true' AND t.refs(:'A10') = 0, 'neaktívny účet bez razení sa dá zmazať a nezostal po ňom žiadny odkaz');

-- ===== 11. prenos organizácie
SELECT t.ok((org_transfer.drift_cols() -> 'public.profiles') = ((SELECT v FROM t.stav30 WHERE k = 'drift_prof')::jsonb || '"deactivated_at"'::jsonb), 'prenos: stĺpec deactivated_at pribudol do sledovaných stĺpcov profilov (a nič iné)');
SELECT t.ok(md5((org_transfer.drift_cols() - 'public.profiles')::text) = (SELECT v FROM t.stav30 WHERE k = 'drift_rest')
        AND (SELECT v FROM t.stav30 WHERE k = 'spec') = (SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s)
        AND (SELECT v FROM t.stav30 WHERE k = 'refs') = (SELECT md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r),
            'prenos: zoznam tabuliek (spec) a stĺpcov s odkazmi (import_refs) sú nezmenené');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná všetko');
SELECT t.sw(:'A1', :'A7', false) AS d7 \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT (public.org_export_begin(false)) ->> 'transfer_id' AS tid2 \gset
SELECT public.org_transfer_cancel();
RESET ROLE;
SELECT t.ok(:'tid2' IS NOT NULL, 'export organizácie sa začne aj s neaktívnym zamestnancom (a dá sa zrušiť)');

-- ===== 12. nič iné sa nezmenilo
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'def:%' AND s.k NOT IN ('def:kiosk_punch', 'def:kiosk_sync', 'def:kiosk_pin_login', 'def:kiosk_login_punch', 'def:kiosk_offline_pin_punch', 'def:kiosk_identify')
              AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))),
            'ostatné funkcie (kiosk, opravy, prenos, zmazanie účtu, hash reťaz) sú presne pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'acl:%'
              AND s.v IS DISTINCT FROM (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'práva upravených aj ostatných funkcií sú pôvodné');
SELECT t.ok(NOT EXISTS (
  SELECT 1 FROM (VALUES
  ('kiosk_punch', $q$  ELSIF EXISTS (SELECT 1 FROM public.profiles q WHERE q.id = uid AND q.deactivated_at IS NOT NULL AND q.deactivated_at <= _client_time) THEN
    rejected := 'card_not_valid';
  ELSIF public.is_closed(uid, _client_time) THEN
    rejected := 'closed_month';$q$, $q$  ELSIF public.is_closed(uid, _client_time) THEN
    rejected := 'closed_month';$q$),
  ('kiosk_sync', $q$WHERE c.organization_id = k.organization_id AND c.status = 'active' AND p.deactivated_at IS NULL), '[]'::jsonb),$q$, $q$WHERE c.organization_id = k.organization_id AND c.status = 'active'), '[]'::jsonb),$q$),
  ('kiosk_pin_login', $q$OR public.app_punch_allowed(uid, now())
     OR EXISTS (SELECT 1 FROM public.profiles q WHERE q.id = uid AND q.deactivated_at IS NOT NULL) THEN$q$, $q$OR public.app_punch_allowed(uid, now()) THEN$q$),
  ('kiosk_login_punch', $q$  IF NOT FOUND THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  IF EXISTS (SELECT 1 FROM public.profiles q WHERE q.id = lg.user_id AND q.deactivated_at IS NOT NULL) THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
$q$, $q$  IF NOT FOUND THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
$q$),
  ('kiosk_offline_pin_punch', $q$  ELSIF public.app_punch_allowed(uid, _client_time)
     OR EXISTS (SELECT 1 FROM public.profiles q WHERE q.id = uid AND q.deactivated_at IS NOT NULL AND q.deactivated_at <= _client_time) THEN$q$, $q$  ELSIF public.app_punch_allowed(uid, _client_time) THEN$q$),
  ('kiosk_identify', $q$  IF uid IS NOT NULL AND EXISTS (SELECT 1 FROM public.profiles q WHERE q.id = uid AND q.deactivated_at IS NOT NULL) THEN RETURN NULL; END IF;
  RETURN uid;
$q$, $q$  RETURN uid;
$q$)
  ) AS v(fn, nova, stara)
  WHERE replace((SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = v.fn), v.nova, v.stara)
        IS DISTINCT FROM (SELECT s.v FROM t.stav30 s WHERE s.k = 'def:' || v.fn)),
  'šesť funkcií kiosku: po vrátení jedinej doplnenej podmienky sú presne pôvodné (menia sa len tieto podmienky)');
SELECT t.ok((SELECT count(*) = 6 FROM t.stav30 s WHERE s.k IN ('def:kiosk_punch', 'def:kiosk_sync', 'def:kiosk_pin_login', 'def:kiosk_login_punch', 'def:kiosk_offline_pin_punch', 'def:kiosk_identify')
              AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))),
            'všetkých šesť funkcií kiosku sa skutočne zmenilo');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'pol:%'
              AND s.v IS DISTINCT FROM (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND tablename = substr(s.k, 5))),
            'politiky RLS (profiles, punches, corrections, user_roles, audit_log) sú pôvodné');
SELECT t.ok((SELECT string_agg(g.tgname, ',' ORDER BY g.tgname) FROM pg_trigger g WHERE g.tgrelid = 'public.punches'::regclass AND NOT g.tgisinternal)
            = (SELECT v FROM t.stav30 WHERE k = 'trg:punches') || ',b_punches_active_guard' OR (SELECT v FROM t.stav30 WHERE k = 'trg:punches') < 'b',
            'spúšťače na razeniach: pôvodné a jeden nový');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'trg:%' AND s.k <> 'trg:punches'
              AND s.v IS DISTINCT FROM (SELECT string_agg(g.tgname, ',' ORDER BY g.tgname) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace AND c.relname = substr(s.k, 5)))
        AND NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'trgdef:%'
              AND s.v IS DISTINCT FROM (SELECT pg_get_triggerdef(g.oid) FROM pg_trigger g WHERE g.tgname = substr(s.k, 8) AND NOT g.tgisinternal AND g.tgrelid IN ('public.profiles'::regclass, 'public.punches'::regclass, 'public.user_roles'::regclass, 'public.corrections'::regclass))),
            'spúšťače na profiloch, rolách a opravách a definície pôvodných spúšťačov sú nezmenené');
SELECT t.ok((SELECT v FROM t.stav30 WHERE k = 'cols:profiles') || ',deactivated_at' = (SELECT string_agg(column_name, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles')
        AND NOT EXISTS (SELECT 1 FROM t.stav30 s WHERE s.k LIKE 'cols:%' AND s.k <> 'cols:profiles'
              AND s.v IS DISTINCT FROM (SELECT string_agg(column_name, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = substr(s.k, 6))),
            'stĺpce: profiles má jeden pribudnutý stĺpec, ostatné tabuľky sú nezmenené');
SELECT t.ok((SELECT v FROM t.stav30 WHERE k = 'tables') = (SELECT string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public'), 'migrácia nepridala ani nezrušila žiadnu tabuľku');
SELECT t.ok(org_transfer.chain_problems_live(ARRAY[:'A2', :'A6']::uuid[]) = 0, 'hash reťaz razení drží (aj po neskoro doručených razeniach)');
SELECT t.ok((SELECT count(*) = 1 FROM public.profiles WHERE deactivated_at IS NOT NULL) AND (SELECT deactivated_at IS NOT NULL FROM public.profiles WHERE id = :'A7'), 'na konci je neaktívny len A7 (rolu skúša návratový skript)');
