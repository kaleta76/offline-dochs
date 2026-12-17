-- Testy migrácie 0029 (zmazanie účtu zamestnanca bez razení); spúšťa sa až po nej (tools/sql_test/0029.sh).
-- Zlyhanie ukončí test chybou "TEST ZLYHAL". Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set B2 'b2000000-0000-4000-8000-000000000002'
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
\set A15 'af000000-0000-4000-8000-000000000015'
\set B3 'b3000000-0000-4000-8000-000000000003'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset
SELECT code AS inv_a FROM public.organization_invites WHERE organization_id = :'org_a' \gset

-- Pomocné volania. t.sum / t.del: ako prihlásený používateľ `who` (role authenticated); `who` NULL = prihlásenie bez identity.
CREATE FUNCTION t.sum(who uuid, target uuid) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', coalesce(who::text, ''), true); SET LOCAL ROLE authenticated; RETURN public.employee_delete_summary(target); END $$;
CREATE FUNCTION t.del(who uuid, target uuid, confirm text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', coalesce(who::text, ''), true); SET LOCAL ROLE authenticated; RETURN public.employee_delete(target, confirm); END $$;
-- Dôvody zamietnutia pre účet `target` podľa zhrnutia pre správcu A1, zoradené (text).
CREATE FUNCTION t.reasons(target uuid) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(r, ',' ORDER BY r), '') FROM jsonb_array_elements_text(t.sum('a1000000-0000-4000-8000-000000000001', target) -> 'reasons') r $$;
-- Počet riadkov, ktoré odkazujú na identifikátor (v ktoromkoľvek stĺpci typu uuid v schémach public a auth). Audit sa zámerne nemaže, preto sa nepočíta.
CREATE FUNCTION t.refs(uid uuid) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE c record; n bigint; total bigint := 0;
BEGIN
  FOR c IN SELECT table_schema AS s, table_name AS tn, column_name AS cn FROM information_schema.columns
            WHERE table_schema IN ('public', 'auth') AND data_type = 'uuid'
              AND (table_schema, table_name) IN (SELECT table_schema, table_name FROM information_schema.tables WHERE table_type = 'BASE TABLE')
              AND NOT (table_schema = 'public' AND table_name = 'audit_log') LOOP
    EXECUTE format('SELECT count(*) FROM %I.%I WHERE %I = $1', c.s, c.tn, c.cn) INTO n USING uid;
    IF n > 0 THEN RAISE NOTICE 'odkaz: %.%.% = % riadkov', c.s, c.tn, c.cn, n; END IF;
    total := total + n;
  END LOOP;
  RETURN total;
END $$;

-- ===== 1. štruktúra a práva
SELECT t.ok((SELECT count(*) = 3 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('employee_delete', 'employee_delete_summary', 'employee_delete_check')),
            'tri nové funkcie existujú (a nie viac ako jedna z každej)');
SELECT t.ok(has_function_privilege('authenticated', 'public.employee_delete(uuid, text)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.employee_delete_summary(uuid)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.employee_delete(uuid, text)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.employee_delete_summary(uuid)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.employee_delete_check(uuid)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.employee_delete_check(uuid)', 'EXECUTE'),
            'práva: správcovské funkcie len pre prihlásených, kontrola nikomu z klientov, nič pre anon');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('employee_delete', 'employee_delete_summary', 'employee_delete_check') AND NOT p.prosecdef)
        AND NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('employee_delete', 'employee_delete_summary', 'employee_delete_check') AND p.proconfig IS NULL),
            'funkcie sú SECURITY DEFINER s pevným search_path');
SET ROLE anon;
SELECT t.must_fail('SELECT public.employee_delete(''a6000000-0000-4000-8000-000000000006'', ''9000006'')', 'permission denied%');
SELECT t.must_fail('SELECT public.employee_delete_summary(''a6000000-0000-4000-8000-000000000006'')', 'permission denied%');
RESET ROLE;
SET ROLE authenticated;
SELECT t.must_fail('SELECT public.employee_delete_check(''a6000000-0000-4000-8000-000000000006'')', 'permission denied%');
RESET ROLE;

-- ===== 2. kto smie volať
SELECT t.must_fail('SELECT t.sum(NULL, ''a6000000-0000-4000-8000-000000000006'')', 'Prihlásenie je potrebné%');
SELECT t.must_fail('SELECT t.del(NULL, ''a6000000-0000-4000-8000-000000000006'', ''9000006'')', 'Prihlásenie je potrebné%');
SELECT t.must_fail('SELECT t.sum(''a2000000-0000-4000-8000-000000000002'', ''a6000000-0000-4000-8000-000000000006'')', 'Nemáte oprávnenie%');
SELECT t.must_fail('SELECT t.del(''a2000000-0000-4000-8000-000000000002'', ''a6000000-0000-4000-8000-000000000006'', ''9000006'')', 'Nemáte oprávnenie%');
SELECT t.must_fail('SELECT t.del(''a7000000-0000-4000-8000-000000000007'', ''a6000000-0000-4000-8000-000000000006'', ''9000006'')', 'Nemáte oprávnenie%');
SELECT t.must_fail('SELECT t.del(''b1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'', ''9000006'')', 'Zamestnanec neexistuje%');
SELECT t.must_fail('SELECT t.sum(''b1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'')', 'Zamestnanec neexistuje%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''b3000000-0000-4000-8000-000000000003'', ''9000003'')', 'Zamestnanec neexistuje%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', gen_random_uuid(), ''9000006'')', 'Zamestnanec neexistuje%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', NULL, ''9000006'')', 'Zamestnanec neexistuje%');
SELECT t.ok(t.err('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''b3000000-0000-4000-8000-000000000003'', ''9000003'')')
          = t.err('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', gen_random_uuid(), ''9000003'')'),
            'cudzia organizácia a neexistujúci účet dávajú rovnakú odpoveď (nedá sa zisťovať, kto existuje)');
SELECT t.ok(EXISTS (SELECT 1 FROM public.profiles WHERE id = :'B3') AND EXISTS (SELECT 1 FROM auth.users WHERE id = :'B3'), 'účet z cudzej organizácie ostal');

-- ===== 3. zhrnutie pre správcu: prečo sa účet nedá zmazať
SELECT t.ok(t.sum(:'A1', :'A6') ->> 'confirm_with' = '9000006' AND (t.sum(:'A1', :'A6') ->> 'allowed')::boolean AND t.reasons(:'A6') = ''
        AND t.sum(:'A1', :'A6') -> 'counts' = '{"cards": 1, "devices": 1, "punches": 0, "requests": 1, "closures": 0, "team": 0, "void_requests": 0, "approved_corrections": 0, "other_corrections": 2}'::jsonb,
            'A6: dá sa zmazať, potvrdenie = osobné číslo, počty: 1 karta, 1 zariadenie, 2 opravy, 1 žiadosť');
SELECT t.ok(t.reasons(:'A1') = 'admin_role,self', 'A1: vlastný účet a správca');
SELECT t.ok(t.reasons(:'A9') = 'admin_role', 'A9: rola správcu');
SELECT t.ok(t.reasons(:'A7') = 'has_team', 'A7: vedúci s tímom (A6)');
SELECT t.ok(t.reasons(:'A14') = 'has_punches', 'A14: má razenia');
SELECT t.ok(t.reasons(:'A2') = 'has_punches', 'A2: má razenia (aj kartu a PIN, ale tie nebránia)');
SELECT t.ok(t.reasons(:'A11') = 'has_void_requests', 'A11: žiadosť o zneplatnenie');
SELECT t.ok(t.reasons(:'A12') = 'has_closures', 'A12: uzávierka mesiaca');
SELECT t.ok(t.reasons(:'A13') = 'has_closures', 'A13: odtlačok uzávierky');
SELECT t.ok(t.reasons(:'A10') = 'has_approved_corrections', 'A10: schválená oprava');
SELECT t.ok((t.sum(:'A1', :'A8') ->> 'allowed')::boolean AND t.sum(:'A1', :'A8') ->> 'confirm_with' = '9000008', 'A8: čistý, dá sa zmazať');

-- ===== 4. odmietnutie nič nezmení (zlé dôvody aj zlé potvrdenie)
SELECT count(*) AS n_prof, (SELECT count(*) FROM auth.users) AS n_users, (SELECT count(*) FROM public.audit_log) AS n_audit FROM public.profiles \gset
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''a1000000-0000-4000-8000-000000000001'', ''9000001'')', 'Účet sa nedá zmazať (dôvody: %self%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''a9000000-0000-4000-8000-000000000009'', ''9000009'')', 'Účet sa nedá zmazať (dôvody: %admin_role%');
SELECT t.must_fail('SELECT t.del(''a9000000-0000-4000-8000-000000000009'', ''a1000000-0000-4000-8000-000000000001'', ''9000001'')', 'Účet sa nedá zmazať (dôvody: %admin_role%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''a7000000-0000-4000-8000-000000000007'', ''9000007'')', 'Účet sa nedá zmazať (dôvody: %has_team%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''ae000000-0000-4000-8000-000000000014'', ''9000014'')', 'Účet sa nedá zmazať (dôvody: %has_punches%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''a2000000-0000-4000-8000-000000000002'', ''9000002'')', 'Účet sa nedá zmazať (dôvody: %has_punches%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''ab000000-0000-4000-8000-000000000011'', ''9000011'')', 'Účet sa nedá zmazať (dôvody: %has_void_requests%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''ac000000-0000-4000-8000-000000000012'', ''9000012'')', 'Účet sa nedá zmazať (dôvody: %has_closures%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''ad000000-0000-4000-8000-000000000013'', ''9000013'')', 'Účet sa nedá zmazať (dôvody: %has_closures%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''aa000000-0000-4000-8000-000000000010'', ''9000010'')', 'Účet sa nedá zmazať (dôvody: %has_approved_corrections%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'', ''9000007'')', 'Potvrdenie sa nezhoduje%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'', '''')', 'Potvrdenie sa nezhoduje%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'', NULL)', 'Potvrdenie sa nezhoduje%');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'', ''a6000000'')', 'Potvrdenie sa nezhoduje%');
SELECT t.ok((SELECT count(*) FROM public.profiles) = :n_prof AND (SELECT count(*) FROM auth.users) = :n_users AND (SELECT count(*) FROM public.audit_log) = :n_audit,
            'po všetkých odmietnutiach sa nezmenil ani profil, ani účet, ani audit');

-- ===== 5. prebiehajúci prenos organizácie zmazanie blokuje
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT (public.org_export_begin(false)) ->> 'transfer_id' AS tid \gset
RESET ROLE;
SELECT t.ok(t.reasons(:'A8') = 'transfer_active', 'počas prenosu: dôvod transfer_active');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''a8000000-0000-4000-8000-000000000008'', ''9000008'')', 'Účet sa nedá zmazať (dôvody: %transfer_active%');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.org_transfer_cancel();
RESET ROLE;
SELECT t.ok(t.reasons(:'A8') = '', 'po zrušení prenosu je zmazanie znova možné');

-- ===== 6. zmazanie A6 (všetko, čo k nemu patrí, ide s ním)
SELECT t.ok(t.refs(:'A6') > 10, 'pred zmazaním sú na A6 naviazané riadky v mnohých tabuľkách (' || t.refs(:'A6') || ')');
SELECT count(*) AS cards_pred FROM public.employee_cards WHERE user_id <> :'A6' \gset
SELECT count(*) AS pins_pred FROM public.kiosk_pins WHERE user_id <> :'A6' \gset
SELECT count(*) AS roles_pred FROM public.user_roles WHERE user_id <> :'A6' \gset
SELECT coalesce(max(id), 0) AS audit_max FROM public.audit_log \gset
SELECT md5(string_agg(id || user_id::text || record_hash, '|' ORDER BY id)) AS punch_md5 FROM public.punches \gset
SELECT t.del(:'A1', :'A6', '9000006') AS r6 \gset
SELECT t.ok(:'r6'::jsonb ->> 'deleted' = 'true' AND (:'r6'::jsonb -> 'counts' ->> 'other_corrections')::int = 2, 'zmazanie A6 vrátilo deleted = true a počty');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = :'A6') AND NOT EXISTS (SELECT 1 FROM auth.users WHERE id = :'A6'), 'profil aj prihlasovací účet A6 sú preč');
SELECT t.ok(t.refs(:'A6') = 0, 'v žiadnej tabuľke (public ani auth) nezostal žiadny riadok s identifikátorom A6');
SELECT t.ok((SELECT count(*) FROM public.employee_cards WHERE user_id <> :'A6') = :cards_pred AND (SELECT count(*) FROM public.kiosk_pins WHERE user_id <> :'A6') = :pins_pred
        AND (SELECT count(*) FROM public.user_roles WHERE user_id <> :'A6') = :roles_pred, 'karty, PIN-y a roly ostatných ostali');
SELECT t.ok((SELECT md5(string_agg(id || user_id::text || record_hash, '|' ORDER BY id)) FROM public.punches) = :'punch_md5' AND org_transfer.chain_problems_live(ARRAY[:'A2', :'A3', :'A14']::uuid[]) = 0,
            'razenia ostatných sú nezmenené a hash reťaz drží');
SELECT t.ok((SELECT count(*) = 1 FROM public.audit_log WHERE id > :audit_max AND action = 'employee.deleted' AND target = :'A6' AND actor = :'A1'), 'v audite je jeden záznam employee.deleted s identifikátorom a správcom');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE id > :audit_max AND (coalesce(details::text, '') || coalesce(target, '')) ~ '(9000006|a6@test|sap|email|full_name|pin|code)'),
            'nový audit neobsahuje osobné číslo, e-mail, meno ani kód');
SELECT t.ok((SELECT jsonb_object_keys_count FROM (SELECT count(*) AS jsonb_object_keys_count FROM public.audit_log a, jsonb_object_keys(a.details) WHERE a.id > :audit_max AND a.action = 'employee.deleted') x) = 4,
            'audit employee.deleted nesie len štyri počty');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''a6000000-0000-4000-8000-000000000006'', ''9000006'')', 'Zamestnanec neexistuje%');
SELECT t.ok((SELECT count(*) >= 5 FROM public.audit_log WHERE actor = :'A6' OR target = :'A6' OR details::text LIKE '%' || :'A6' || '%')
        AND NOT EXISTS (SELECT 1 FROM public.audit_log WHERE (actor = :'A6' OR target = :'A6' OR details::text LIKE '%' || :'A6' || '%') AND details::text ~* '(e-?mail|full_name|@test)'),
            'história auditu o A6 ostala a neobsahuje meno ani e-mail');
-- vedúci A7 už nemá tím a môže sa zmazať; rola vedúceho aj výber „vedúci → zamestnanec“ idú s ním
SELECT t.ok(t.reasons(:'A7') = '', 'A7 po zmazaní tímu už zmazať ide');
INSERT INTO public.correction_auto_approvals (user_id, manager_id) VALUES (:'A8', :'A7');

-- ===== 7. druhý správca zmaže A7 (vedúceho), potom A8 (čistý účet bez čohokoľvek)
SELECT t.del(:'A9', :'A7', '9000007') AS r7 \gset
SELECT t.ok(:'r7'::jsonb ->> 'deleted' = 'true' AND t.refs(:'A7') = 0 AND NOT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = :'A7'), 'A7 je zmazaný aj s rolou vedúceho, nezostal ani odkaz na neho');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.correction_auto_approvals WHERE user_id = :'A8' OR manager_id = :'A7'), 'voľba automatického schvaľovania, kde bol A7 vedúci, je preč');
SELECT t.ok(EXISTS (SELECT 1 FROM public.profiles WHERE id = :'A8'), 'A8 pri zmazaní vedúceho ostal');
SELECT t.del(:'A9', :'A8', ' 9000008 ') AS r8 \gset
SELECT t.ok(:'r8'::jsonb ->> 'deleted' = 'true' AND t.refs(:'A8') = 0, 'A8 je zmazaný (potvrdenie s medzerami okolo čísla stačí)');

-- ===== 8. účet bez osobného čísla sa potvrdzuje prvými 8 znakmi identifikátora
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES (:'A15', 'a15@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000015'));
ALTER TABLE public.profiles DISABLE TRIGGER USER;
UPDATE public.profiles SET sap_id = NULL WHERE id = :'A15';
ALTER TABLE public.profiles ENABLE TRIGGER USER;
SELECT t.ok(EXISTS (SELECT 1 FROM public.profiles WHERE id = :'A15' AND sap_id IS NULL), 'príprava: A15 nemá osobné číslo');
SELECT t.ok(t.sum(:'A1', :'A15') ->> 'confirm_with' = 'af000000', 'bez osobného čísla je potvrdenie prvých 8 znakov identifikátora');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''af000000-0000-4000-8000-000000000015'', ''9000015'')', 'Potvrdenie sa nezhoduje%');

-- ===== 9. atomicita: keď zlyhá posledný krok, nezmení sa nič (A15 má žiadosť, voľbu a opravu)
INSERT INTO public.corrections (user_id, code, direction, at_time, reason) VALUES (:'A15', 'WORK', 'IN', now() - interval '1 day', 'oprava A15');
INSERT INTO public.notification_preferences (user_id, new_devices) VALUES (:'A15', true);
INSERT INTO public.personnel_requests (user_id, requested_number) VALUES (:'A15', '9000115');
INSERT INTO public.user_roles (user_id, role) VALUES (:'A15', 'manager');
CREATE FUNCTION t.zlyhaj() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'TEST: simulovaná chyba pri mazaní účtu'; END $$;
CREATE TRIGGER t_zlyhaj BEFORE DELETE ON auth.users FOR EACH ROW EXECUTE FUNCTION t.zlyhaj();
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''af000000-0000-4000-8000-000000000015'', ''af000000'')', 'TEST: simulovaná chyba%');
SELECT t.ok(EXISTS (SELECT 1 FROM public.profiles WHERE id = :'A15') AND EXISTS (SELECT 1 FROM auth.users WHERE id = :'A15')
        AND EXISTS (SELECT 1 FROM public.corrections WHERE user_id = :'A15') AND EXISTS (SELECT 1 FROM public.notification_preferences WHERE user_id = :'A15')
        AND EXISTS (SELECT 1 FROM public.personnel_requests WHERE user_id = :'A15') AND EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = :'A15')
        AND NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'employee.deleted' AND target = :'A15'),
            'po zlyhaní posledného kroku ostalo všetko z A15 (oprava, žiadosť, voľba, rola) a v audite nie je záznam');
DROP TRIGGER t_zlyhaj ON auth.users;
SELECT t.del(:'A1', :'A15', 'af000000') AS r15 \gset
SELECT t.ok(:'r15'::jsonb ->> 'deleted' = 'true' AND t.refs(:'A15') = 0, 'po odstránení poruchy sa A15 zmaže celý');

-- ===== 10. nič iné sa nezmenilo
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav29 s WHERE s.k LIKE 'def:%'
              AND s.v IS DISTINCT FROM (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'existujúce funkcie sú presne pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav29 s WHERE s.k LIKE 'acl:%'
              AND s.v IS DISTINCT FROM (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'práva existujúcich funkcií sú pôvodné');
SELECT t.ok((SELECT v FROM t.stav29 WHERE k = 'pol:profiles') = (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'profiles')
        AND (SELECT v FROM t.stav29 WHERE k = 'pol:punches') = (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'punches')
        AND (SELECT v FROM t.stav29 WHERE k = 'pol:user_roles') = (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'user_roles'),
            'politiky RLS na profiles, punches a user_roles sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav29 s WHERE s.k LIKE 'trg:%'
              AND s.v IS DISTINCT FROM (SELECT md5(string_agg(pg_get_triggerdef(g.oid), '|' ORDER BY g.tgname)) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace AND c.relname = substr(s.k, 5))),
            'spúšťače na profiles, punches, user_roles a corrections sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav29 s WHERE s.k LIKE 'cols:%'
              AND s.v IS DISTINCT FROM (SELECT string_agg(column_name, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = substr(s.k, 6))), 'stĺpce tabuliek sú pôvodné');
SELECT t.ok((SELECT v FROM t.stav29 WHERE k = 'tables') = (SELECT string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public'), 'migrácia nepridala ani nezrušila tabuľku');
SELECT t.ok((SELECT v FROM t.stav29 WHERE k = 'spec') = (SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s)
        AND (SELECT v FROM t.stav29 WHERE k = 'refs') = (SELECT md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r)
        AND (SELECT v FROM t.stav29 WHERE k = 'drift') = md5(org_transfer.drift_cols()::text), 'spec(), import_refs() a drift_cols() prenosu organizácie sú nezmenené');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná všetko');
SELECT t.ok((SELECT count(*) FROM public.profiles WHERE organization_id = :'org_b') = (SELECT profiles_b FROM t.pred29) AND EXISTS (SELECT 1 FROM public.employee_cards c JOIN public.profiles p ON p.id = c.user_id WHERE p.id = :'B2'),
            'organizácia B (iná firma) je celá');
SELECT t.ok((SELECT count(*) FROM public.profiles) = (SELECT profiles FROM t.pred29) - 3 AND (SELECT count(*) FROM auth.users) = (SELECT users FROM t.pred29) - 3
        AND (SELECT count(*) FROM public.punches) = (SELECT punches FROM t.pred29), 'zmazané boli presne tri účty (A6, A7, A8; A15 vznikol až v teste) a žiadne razenie');
