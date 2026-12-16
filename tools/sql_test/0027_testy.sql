-- Testy migrácie 0027 (kiosk PIN a prepínač razenia z aplikácie); spúšťa sa až po nej (tools/sql_test/0027.sh). Zlyhanie ukončí test chybou "TEST ZLYHAL".
-- Údaje sú vymyslené (osobné čísla 9000001 až 9000099, PIN-y a kódy len v tomto teste), žiadne reálne.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set B2 'b2000000-0000-4000-8000-000000000002'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set K2 '2222222222222222222222222222222222222222222222222222222222222222'
\set KB '3333333333333333333333333333333333333333333333333333333333333333'
\set K3 '4444444444444444444444444444444444444444444444444444444444444444'
\set K4 '5555555555555555555555555555555555555555555555555555555555555555'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset

-- Pomocné volania ako neprihlásený kiosk (anon); SET LOCAL ROLE platí do konca príkazu (každý príkaz psql je samostatná transakcia).
CREATE FUNCTION t.login(k text, sap text, pin text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_pin_login(k, sap, pin); END $$;
CREATE FUNCTION t.enroll(k text, sap text, code text, pin text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_pin_enroll(k, sap, code, pin); END $$;
CREATE FUNCTION t.lpunch(k text, lid uuid, code text, dir text, cu uuid) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_login_punch(k, lid, code, dir, cu); END $$;
CREATE FUNCTION t.tap(k text, fp text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_tap(k, fp); END $$;
CREATE FUNCTION t.sync(k text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_sync(k); END $$;
CREATE FUNCTION t.pinset(k text, fp text, pin text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_pin_set(k, fp, pin); END $$;
CREATE FUNCTION t.cardpunch(k text, fp text, cu uuid, ct timestamptz) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_punch(k, fp, 'WORK', 'IN', cu, ct); END $$;
-- Okno chýb kiosku sa v teste vynuluje (inak by limit 10 chýb za 10 minút blokoval ďalšie časti).
CREATE FUNCTION t.reset_kiosks() RETURNS void LANGUAGE sql AS $$ UPDATE public.kiosks SET pin_fail_n = 0, pin_fail_since = NULL $$;

-- ===== 0. príprava: štyri kiosky v organizácii A (K1 hlavný, K2 druhý, K3 s 60-znakovým názvom, K4 na zrušenie), jeden v B; karty A2 a B2
SELECT repeat('D', 60) AS lbl60 \gset
SET ROLE anon;
SELECT public.kiosk_register(:'K1', 'Vchod A') ->> 'pairing_code' AS pc1 \gset
SELECT public.kiosk_register(:'K2', 'Druhy vchod') ->> 'pairing_code' AS pc2 \gset
SELECT public.kiosk_register(:'K3', 'Dlhy nazov') ->> 'pairing_code' AS pc3 \gset
SELECT public.kiosk_register(:'K4', 'Zrusit') ->> 'pairing_code' AS pc4 \gset
SELECT public.kiosk_register(:'KB', 'Vchod B') ->> 'pairing_code' AS pcb \gset
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_approve(:'pc1', 'Vchod A') AS kid_a \gset
SELECT public.kiosk_approve(:'pc2', 'Druhy vchod') AS kid_a2 \gset
SELECT public.kiosk_approve(:'pc3', :'lbl60') AS kid_a3 \gset
SELECT public.kiosk_approve(:'pc4', 'Zrusit') AS kid_a4 \gset
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.kiosk_approve(:'pcb', 'Vchod B') AS kid_b \gset
RESET ROLE;
SELECT t.tap(:'K1', t.fp('A2-karta')) ->> 'claim_code' AS cl_a2 \gset
SELECT t.tap(:'KB', t.fp('B2-karta')) ->> 'claim_code' AS cl_b2 \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_assign(:'cl_a2', :'A2') AS card_a2 \gset
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.card_assign(:'cl_b2', :'B2') AS card_b2 \gset
RESET ROLE;
SELECT t.ok(:'kid_a' IS NOT NULL AND :'kid_b' IS NOT NULL AND :'card_a2' IS NOT NULL AND :'card_b2' IS NOT NULL, 'príprava: kiosky a karty A2 a B2 sú pripravené');

-- ===== 1. štruktúra, práva a nemennosť ostatných funkcií
SELECT t.ok((SELECT bool_and(c.relrowsecurity) FROM pg_class c WHERE c.oid = ANY (ARRAY['public.kiosk_org_options'::regclass, 'public.employee_punch_options'::regclass,
              'public.kiosk_pin_invites'::regclass, 'public.kiosk_logins'::regclass])), 'nové tabuľky majú zapnuté RLS');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.table_privileges WHERE table_schema = 'public'
              AND table_name IN ('kiosk_org_options', 'employee_punch_options', 'kiosk_pin_invites', 'kiosk_logins') AND grantee IN ('anon', 'authenticated', 'PUBLIC')),
            'nové tabuľky nemajú pre klienta žiadne právo na tabuľku');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.column_privileges WHERE table_schema = 'public'
              AND table_name IN ('kiosk_org_options', 'employee_punch_options', 'kiosk_pin_invites', 'kiosk_logins') AND grantee IN ('anon', 'authenticated', 'PUBLIC')),
            'nové tabuľky nemajú pre klienta žiadne právo na stĺpce');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.column_privileges WHERE table_schema = 'public' AND grantee IN ('anon', 'authenticated', 'PUBLIC')
              AND ((table_name = 'kiosk_pins' AND column_name IN ('fail_n', 'locked_until', 'pin_hash'))
                OR (table_name = 'kiosks' AND column_name IN ('pin_fail_n', 'pin_fail_since', 'device_token_hash')))),
            'nové stĺpce počítadiel ostávajú pre klienta skryté (aj odtlačky)');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.must_fail('SELECT fail_n FROM public.kiosk_pins', 'permission denied%');
SELECT t.must_fail('SELECT pin_fail_n FROM public.kiosks', 'permission denied%');
SELECT t.must_fail('SELECT * FROM public.kiosk_pin_invites', 'permission denied%');
SELECT t.must_fail('SELECT * FROM public.kiosk_logins', 'permission denied%');
SELECT t.must_fail('SELECT * FROM public.employee_punch_options', 'permission denied%');
SELECT t.must_fail('SELECT * FROM public.kiosk_org_options', 'permission denied%');
RESET ROLE;
SELECT t.ok(has_function_privilege('anon', 'public.kiosk_pin_login(text, text, text)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_pin_login(text, text, text)', 'EXECUTE')
        AND has_function_privilege('anon', 'public.kiosk_login_punch(text, uuid, text, text, uuid)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_login_punch(text, uuid, text, text, uuid)', 'EXECUTE')
        AND has_function_privilege('anon', 'public.kiosk_pin_enroll(text, text, text, text)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_pin_enroll(text, text, text, text)', 'EXECUTE'),
            'funkcie kiosku volá kiosk (anon) aj prihlásený');
SELECT t.ok(NOT has_function_privilege('anon', 'public.kiosk_pin_invite(uuid)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_pin_invite(uuid)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.app_punch_set(uuid, boolean)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.app_punch_set(uuid, boolean)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.app_punch_set_many(uuid[], boolean)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.app_punch_set_many(uuid[], boolean)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.app_punch_enable_all()', 'EXECUTE') AND has_function_privilege('authenticated', 'public.app_punch_enable_all()', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.kiosk_org_options_set(boolean, boolean)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_org_options_set(boolean, boolean)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.my_app_punch()', 'EXECUTE') AND has_function_privilege('authenticated', 'public.my_app_punch()', 'EXECUTE'),
            'funkcie správcu a my_app_punch volá len prihlásený');
SELECT t.ok(NOT has_function_privilege('anon', 'public.app_punch_allowed(uuid, timestamptz)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.app_punch_allowed(uuid, timestamptz)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.app_punch_apply(uuid, uuid[], boolean, uuid)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.kiosk_pin_weak(text, text)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.kiosk_pin_blocked(uuid)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.kiosk_pin_failed(uuid)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.kiosk_last_punch(uuid)', 'EXECUTE'),
            'interné funkcie nevolá klient');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.routine_privileges WHERE routine_schema = 'public' AND grantee = 'PUBLIC'
              AND routine_name IN ('kiosk_pin_login', 'kiosk_login_punch', 'kiosk_pin_enroll', 'kiosk_pin_invite', 'app_punch_set', 'app_punch_set_many', 'app_punch_enable_all',
                                   'kiosk_org_options_set', 'my_app_punch', 'app_punch_allowed', 'app_punch_apply', 'kiosk_pin_weak', 'kiosk_pin_blocked', 'kiosk_pin_failed', 'kiosk_last_punch')),
            'PUBLIC nemá právo na žiadnu novú funkciu');
SELECT t.ok((SELECT bool_and(p.proconfig::text LIKE '%search_path=%') AND count(*) = 15 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
              AND p.proname IN ('kiosk_pin_login', 'kiosk_login_punch', 'kiosk_pin_enroll', 'kiosk_pin_invite', 'app_punch_set', 'app_punch_set_many', 'app_punch_enable_all',
                                'kiosk_org_options_set', 'my_app_punch', 'app_punch_allowed', 'app_punch_apply', 'kiosk_pin_weak', 'kiosk_pin_blocked', 'kiosk_pin_failed', 'kiosk_last_punch')),
            'všetkých 15 nových funkcií má pevný search_path a je jediných (bez preťažení)');
SELECT t.ok((SELECT bool_and(p.prosecdef) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
              AND p.proname IN ('kiosk_pin_login', 'kiosk_login_punch', 'kiosk_pin_enroll', 'kiosk_pin_invite', 'app_punch_set', 'app_punch_set_many', 'app_punch_enable_all',
                                'kiosk_org_options_set', 'my_app_punch', 'app_punch_allowed', 'app_punch_apply', 'kiosk_pin_blocked', 'kiosk_pin_failed', 'kiosk_last_punch')),
            'funkcie pracujúce s tabuľkami sú SECURITY DEFINER');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav27 s WHERE s.k LIKE 'acl:%'
              AND s.v IS DISTINCT FROM (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))),
            'nahradené funkcie majú tie isté práva ako pred migráciou');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav27 s WHERE s.k LIKE 'def:%'
              AND s.v IS DISTINCT FROM (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))),
            'kiosk_punch, kiosk_register, kiosk_approve, kiosk_revoke, card_*, punches_chain a ďalšie sa nezmenili');
SELECT t.ok((SELECT v FROM t.stav27 WHERE k = 'pol') = (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
               FROM pg_policies WHERE schemaname = 'public' AND tablename = 'punches'), 'politiky na punches sa nezmenili');
SELECT t.ok((SELECT v FROM t.stav27 WHERE k = 'grants') = (SELECT md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name))
               FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name = 'punches'), 'práva na punches sa nezmenili');
SELECT t.ok((SELECT v FROM t.stav27 WHERE k = 'cols:kiosks') || ',pin_fail_n,pin_fail_since' = (SELECT string_agg(column_name, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'kiosks')
        AND (SELECT v FROM t.stav27 WHERE k = 'cols:kiosk_pins') || ',fail_n,locked_until' = (SELECT string_agg(column_name, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'kiosk_pins'),
            'kiosks a kiosk_pins majú len dva nové stĺpce na konci');
SELECT t.ok((SELECT pin_fail_n = 0 AND pin_fail_since IS NULL FROM public.kiosks WHERE id = :'kid_a'), 'nové počítadlá kiosku začínajú na nule');

-- ===== 2. kiosk_pin_weak
SELECT t.ok(public.kiosk_pin_weak('111111', '9000002') AND public.kiosk_pin_weak('00000000', '9000002') AND public.kiosk_pin_weak('123456', '9000002') AND public.kiosk_pin_weak('234567', '9000002')
        AND public.kiosk_pin_weak('12345678', '9000002') AND public.kiosk_pin_weak('654321', '9000002') AND public.kiosk_pin_weak('98765432', '9000002') AND public.kiosk_pin_weak('012345', '9000002'),
            'rovnaké číslice a súvislé rady sú slabé');
SELECT t.ok(public.kiosk_pin_weak('9000002', '9000002') AND public.kiosk_pin_weak('000002', '9000002') AND public.kiosk_pin_weak('900000', '9000002') AND public.kiosk_pin_weak('90000012', '90000012')
        AND NOT public.kiosk_pin_weak('482916', '9000002') AND NOT public.kiosk_pin_weak('135790', '9000002') AND NOT public.kiosk_pin_weak('715396', '9000002') AND NOT public.kiosk_pin_weak('482916', NULL),
            'zhoda s osobným číslom (celé, koniec, začiatok) je slabá, bežný PIN nie');

-- ===== 3. kiosk_pin_set (karta): 6 až 8 číslic, nie triviálny
SELECT t.pinset(:'K1', t.fp('A2-karta'), '1234') ->> 'result' AS r1 \gset
SELECT t.pinset(:'K1', t.fp('A2-karta'), '12345') ->> 'result' AS r2 \gset
SELECT t.pinset(:'K1', t.fp('A2-karta'), '123456') ->> 'result' AS r3 \gset
SELECT t.pinset(:'K1', t.fp('A2-karta'), '9000002') ->> 'result' AS r4 \gset
SELECT t.pinset(:'K1', t.fp('A2-karta'), '123456789') ->> 'result' AS r5 \gset
SELECT t.pinset(:'K1', t.fp('A3-neznama'), '482916') ->> 'result' AS r6 \gset
SELECT t.ok(:'r1' = 'bad_pin' AND :'r2' = 'bad_pin' AND :'r3' = 'bad_pin' AND :'r4' = 'bad_pin' AND :'r5' = 'bad_pin' AND :'r6' = 'unknown_card', 'PIN 4 či 5 číslic, rad, osobné číslo či 9 číslic sa odmietne, neznáma karta tiež');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A2'), 'po odmietnutí nevznikol PIN');
SELECT t.pinset(:'K1', t.fp('A2-karta'), '482916') ->> 'result' AS r7 \gset
SELECT t.pinset(:'K1', t.fp('A2-karta'), '135790') ->> 'result' AS r8 \gset
SELECT t.ok(:'r7' = 'ok' AND :'r8' = 'already_set', 'dobrý PIN sa nastaví, druhý raz už_nastavený');
SELECT t.pinset(:'KB', t.fp('B2-karta'), '715396') ->> 'result' AS r9 \gset
SELECT t.ok(:'r9' = 'ok', 'PIN B2 nastavený');
SELECT t.ok((SELECT pin_hash LIKE '$2%' AND pin_hash <> '482916' AND fail_n = 0 AND locked_until IS NULL FROM public.kiosk_pins WHERE user_id = :'A2'), 'uložený je bcrypt odtlačok, počítadlá sú nulové');

-- ===== 4. kiosk_tap: has_pin, zneplatnené razenia sa nepočítajú, ostatné ako predtým
SELECT t.tap(:'K1', t.fp('A2-karta')) AS tp1 \gset
SELECT t.ok((:'tp1'::jsonb ->> 'known')::boolean AND :'tp1'::jsonb ->> 'sap_id' = '9000002' AND (:'tp1'::jsonb ->> 'has_pin')::boolean AND jsonb_typeof(:'tp1'::jsonb -> 'last_punch') = 'null',
            'známa karta s PIN-om: known, sap_id, has_pin = true, bez razenia');
SELECT t.cardpunch(:'K1', t.fp('A2-karta'), gen_random_uuid(), now() - interval '3 minutes') ->> 'result' AS cp1 \gset
SELECT t.ok(:'cp1' = 'ok', 'razenie kartou po migrácii funguje');
SELECT t.tap(:'K1', t.fp('A2-karta')) AS tp2 \gset
SELECT t.ok(:'tp2'::jsonb -> 'last_punch' ->> 'direction' = 'IN', 'posledné razenie je IN');
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), :'A2', 'WORK', 'OUT', now() - interval '2 minutes', 'terminal');
SELECT t.tap(:'K1', t.fp('A2-karta')) -> 'last_punch' ->> 'direction' AS dir_out \gset
SELECT t.ok(:'dir_out' = 'OUT', 'posledné razenie je OUT (razenie z PWA)');
UPDATE public.punches SET voided_at = now() WHERE user_id = :'A2' AND direction = 'OUT';
SELECT t.tap(:'K1', t.fp('A2-karta')) -> 'last_punch' ->> 'direction' AS dir_in \gset
SELECT t.ok(:'dir_in' = 'IN', 'zneplatnené OUT sa ignoruje, posledné je IN');
UPDATE public.punches SET voided_at = now() WHERE user_id = :'A2' AND direction = 'IN';
SELECT t.tap(:'K1', t.fp('A2-karta')) AS tp3 \gset
SELECT t.ok(jsonb_typeof(:'tp3'::jsonb -> 'last_punch') = 'null', 'po zneplatnení všetkého je posledné razenie prázdne');
SELECT t.tap(:'K1', t.fp('A3-karta')) AS tp4 \gset
SELECT t.ok(NOT (:'tp4'::jsonb ->> 'known')::boolean AND :'tp4'::jsonb ->> 'claim_code' ~ '^[0-9]{6}$' AND NOT (:'tp4'::jsonb) ? 'has_pin', 'neznáma karta dáva kód ako predtým');
SELECT :'tp4'::jsonb ->> 'claim_code' AS cl_a3 \gset

-- ===== 5. kiosk_sync: pin_login, ostatné polia ostali
SELECT t.sync(:'K1') AS sy1 \gset
SELECT t.ok((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(:'sy1'::jsonb) k) = ARRAY['card_key', 'cards', 'kiosk_id', 'label', 'pin_login', 'server_time']
        AND NOT (:'sy1'::jsonb ->> 'pin_login')::boolean AND jsonb_array_length(:'sy1'::jsonb -> 'cards') = 1, 'sync: pôvodné polia a pin_login = false');

-- ===== 6. voľby organizácie a prepínač „razenie z aplikácie“
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT public.my_app_punch() AS mp_a2 \gset
SELECT t.must_fail(format('SELECT public.app_punch_set(%L, false)', :'A3'), 'Nemáte oprávnenie');
SELECT t.must_fail(format('SELECT public.app_punch_set_many(ARRAY[%L]::uuid[], false)', :'A3'), 'Nemáte oprávnenie');
SELECT t.must_fail('SELECT public.app_punch_enable_all()', 'Nemáte oprávnenie');
SELECT t.must_fail('SELECT public.kiosk_org_options_set(false, NULL)', 'Nemáte oprávnenie');
SELECT t.must_fail(format('SELECT public.kiosk_pin_invite(%L)', :'A3'), 'Nemáte oprávnenie');
RESET ROLE;
SET ROLE anon;
SELECT t.must_fail('SELECT public.my_app_punch()', 'permission denied%');
SELECT t.must_fail(format('SELECT public.app_punch_set(%L, false)', :'A3'), 'permission denied%');
RESET ROLE;
SELECT t.ok(:'mp_a2' = 't', 'bez voľby je razenie z aplikácie zapnuté (predvolené)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.employee_punch_options) AND NOT EXISTS (SELECT 1 FROM public.kiosk_org_options), 'po nasadení nie sú žiadne riadky volieb');

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.must_fail(format('SELECT public.app_punch_set(%L, false)', :'B2'), 'Zamestnanec neexistuje v tejto organizácii');
SELECT t.must_fail(format('SELECT public.app_punch_set(%L, NULL)', :'A2'), 'Neplatná hodnota');
SELECT t.must_fail('SELECT public.kiosk_org_options_set(NULL, NULL)', 'Nič na zmenu');
SELECT public.app_punch_set(:'A2', false);
RESET ROLE;
SELECT changed_at AS chg1 FROM public.employee_punch_options WHERE user_id = :'A2' \gset
SELECT pg_sleep(0.05);
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.app_punch_set(:'A2', false);
RESET ROLE;
SELECT t.ok((SELECT changed_at = :'chg1'::timestamptz AND NOT app_punch AND changed_by = :'A1' AND organization_id = :'org_a' FROM public.employee_punch_options WHERE user_id = :'A2'),
            'opakované nastavenie rovnakej hodnoty nemení čas zmeny');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT public.my_app_punch() AS mp_a2b \gset
SELECT set_config('request.jwt.claim.sub', :'A3', false);
SELECT public.my_app_punch() AS mp_a3 \gset
RESET ROLE;
SELECT t.ok(:'mp_a2b' = 'f' AND :'mp_a3' = 't', 'A2 má razenie z aplikácie vypnuté, A3 (bez riadka) zapnuté');
SELECT t.ok(public.app_punch_allowed(:'A2', now() - interval '1 hour') AND NOT public.app_punch_allowed(:'A2', now() + interval '1 hour') AND NOT public.app_punch_allowed(:'A2', now())
        AND NOT public.app_punch_allowed(:'A2', NULL) AND public.app_punch_allowed(:'A3', now()) AND public.app_punch_allowed(gen_random_uuid(), now()),
            'odkladná lehota: razenie s časom pred prepnutím ešte platí, po prepnutí nie; neznámy používateľ = áno');
SELECT t.ok((SELECT count(*) = 2 FROM public.audit_log WHERE action = 'employee.app_punch_set' AND actor = :'A1' AND target = :'A2' AND details = '{"allowed": false}'::jsonb), 'každé nastavenie voľby je v audit_log (aj opakované)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.employee_punch_options WHERE organization_id = :'org_b'), 'organizácia B sa nedotkla');

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.must_fail(format('SELECT public.app_punch_set_many(ARRAY[%L, %L]::uuid[], false)', :'A3', :'B2'), 'Niektorý zamestnanec neexistuje v tejto organizácii. Nič sa nezmenilo.');
SELECT t.must_fail('SELECT public.app_punch_set_many(ARRAY[]::uuid[], false)', 'Zoznam zamestnancov musí mať 1 až 500 položiek');
SELECT t.must_fail('SELECT public.app_punch_set_many(ARRAY(SELECT gen_random_uuid() FROM generate_series(1, 501)), false)', 'Zoznam zamestnancov musí mať 1 až 500 položiek');
RESET ROLE;
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.employee_punch_options WHERE user_id = :'A3'), 'neúspešné hromadné nastavenie nezmenilo nič');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.app_punch_set_many(ARRAY[:'A2', :'A3', :'A3']::uuid[], false) AS many_n \gset
RESET ROLE;
SELECT t.ok(:'many_n' = '2' AND (SELECT count(*) FROM public.employee_punch_options WHERE NOT app_punch) = 2
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'employee.app_punch_set_many' AND (details ->> 'count')::int = 2), 'hromadné nastavenie: 2 zamestnanci, jeden záznam v audit_log');

-- predvolená hodnota organizácie pre zamestnancov bez vlastného riadku
DELETE FROM public.employee_punch_options WHERE organization_id = :'org_a';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_org_options_set(false, NULL);
RESET ROLE;
SELECT t.ok((SELECT NOT app_punch_default AND NOT pin_login FROM public.kiosk_org_options WHERE organization_id = :'org_a'), 'predvolená hodnota vypnutá, prihlásenie PIN-om stále vypnuté');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT public.my_app_punch() AS mp_a2c \gset
RESET ROLE;
SELECT t.ok(:'mp_a2c' = 'f' AND NOT public.app_punch_allowed(:'A3', now()) AND public.app_punch_allowed(:'A3', now() - interval '1 hour'), 'bez riadka platí predvolená hodnota organizácie (s odkladnou lehotou)');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.app_punch_set(:'A3', true);
RESET ROLE;
SELECT t.ok(public.app_punch_allowed(:'A3', now()) AND NOT public.app_punch_allowed(:'A2', now()), 'riadok zamestnanca prebíja predvolenú hodnotu');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.app_punch_enable_all() AS all_n \gset
RESET ROLE;
SELECT t.ok(:'all_n' = '3' AND (SELECT app_punch_default FROM public.kiosk_org_options WHERE organization_id = :'org_a')
        AND (SELECT bool_and(app_punch) AND count(*) = 3 FROM public.employee_punch_options WHERE organization_id = :'org_a')
        AND NOT EXISTS (SELECT 1 FROM public.employee_punch_options WHERE organization_id = :'org_b')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'employee.app_punch_enable_all'), 'núdzové zapnutie: všetci traja zapnutí, predvolená hodnota zapnutá, B sa nedotkla');

-- prihlásenie PIN-om vypnuté: kiosk to vie (sync) a funkcie odpovedia disabled; potom ho správca zapne
SELECT t.login(:'K1', '9000002', '482916') ->> 'result' AS lg_off \gset
SELECT t.enroll(:'K1', '9000003', '12345678', '713094') ->> 'result' AS en_off \gset
SELECT t.ok(:'lg_off' = 'disabled' AND :'en_off' = 'disabled' AND NOT (t.sync(:'K1') ->> 'pin_login')::boolean, 'pri vypnutej voľbe organizácie: disabled a pin_login = false');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_org_options_set(NULL, true);
RESET ROLE;
SELECT t.ok((t.sync(:'K1') ->> 'pin_login')::boolean AND (SELECT app_punch_default AND pin_login FROM public.kiosk_org_options WHERE organization_id = :'org_a')
        AND (t.sync(:'KB') ->> 'pin_login')::boolean IS NOT TRUE AND (SELECT count(*) = 2 FROM public.audit_log WHERE action = 'kiosk.options_set'), 'zapnuté prihlásenie PIN-om vidí len kiosk organizácie A');

-- ===== 7. kód na PIN (kiosk_pin_invite) a prvý PIN (kiosk_pin_enroll)
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.must_fail(format('SELECT public.kiosk_pin_invite(%L)', :'A2'), 'Zamestnanec už má kiosk PIN. Najprv ho zrušte.');
SELECT t.must_fail(format('SELECT public.kiosk_pin_invite(%L)', :'B2'), 'Zamestnanec neexistuje v tejto organizácii');
SELECT public.kiosk_pin_invite(:'A3') ->> 'code' AS code1 \gset
SELECT public.kiosk_pin_invite(:'A3') ->> 'code' AS code2 \gset
RESET ROLE;
SELECT t.ok(:'code1' ~ '^[0-9]{8}$' AND :'code2' ~ '^[0-9]{8}$', 'kód má 8 číslic');
SELECT t.ok((SELECT count(*) = 1 AND bool_and(code_hash LIKE '$2%' AND code_hash <> :'code2' AND fail_n = 0 AND expires_at > now() + interval '23 hours 59 minutes' AND expires_at <= now() + interval '24 hours'
                    AND created_by = :'A1' AND organization_id = :'org_a') FROM public.kiosk_pin_invites), 'uložený je len odtlačok, platí 24 hodín, nový kód nahradil predošlý');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE (coalesce(details::text, '') || coalesce(target, '')) LIKE '%' || :'code1' || '%' OR (coalesce(details::text, '') || coalesce(target, '')) LIKE '%' || :'code2' || '%'),
            'kód nie je v audit_log');
SELECT t.ok((SELECT count(*) = 2 FROM public.audit_log WHERE action = 'kiosk.pin_invited' AND target = :'A3' AND details = '{}'::jsonb), 'vydanie kódu je v audit_log bez kódu');
SELECT lpad(((:'code2'::bigint + 1) % 100000000)::text, 8, '0') AS wrong2 \gset
-- tvar vstupu
SELECT t.enroll(:'K1', '9000003', :'code2', '48291') ->> 'result' AS e1 \gset
SELECT t.enroll(:'K1', '9000003', '1234567', '713094') ->> 'result' AS e2 \gset
SELECT t.enroll(:'K1', '90000', :'code2', '713094') ->> 'result' AS e3 \gset
SELECT t.ok(:'e1' = 'bad_request' AND :'e2' = 'bad_request' AND :'e3' = 'bad_request', 'zlý tvar vstupu je bad_request');
-- slabý PIN sa nepočíta ako pokus o kód ani ako chyba kiosku
SELECT t.enroll(:'K1', '9000003', :'code2', '123456') ->> 'result' AS e4 \gset
SELECT t.enroll(:'K1', '9000003', :'code2', '9000003') ->> 'result' AS e5 \gset
SELECT t.ok(:'e4' = 'bad_pin' AND :'e5' = 'bad_pin' AND (SELECT fail_n = 0 FROM public.kiosk_pin_invites WHERE user_id = :'A3')
        AND (SELECT pin_fail_n = 0 FROM public.kiosks WHERE id = :'kid_a'), 'slabý PIN: bad_pin bez započítania pokusu');
-- starý kód po vydaní nového neplatí (okrem náhodnej zhody)
SELECT t.enroll(:'K1', '9000003', :'wrong2', '713094') AS e6 \gset
SELECT t.enroll(:'K1', '9000099', :'wrong2', '713094') AS e7 \gset
SELECT t.ok(:'e6'::jsonb = '{"result": "bad_login"}'::jsonb AND :'e6'::jsonb = :'e7'::jsonb, 'zlý kód a neznáme číslo dávajú tú istú odpoveď');
SELECT t.ok((SELECT fail_n = 1 FROM public.kiosk_pin_invites WHERE user_id = :'A3') AND (SELECT pin_fail_n = 2 FROM public.kiosks WHERE id = :'kid_a'), 'zlý kód: pokus pozvánky a chyba kiosku');
SELECT t.enroll(:'K1', '9000003', :'wrong2', '713094') AS e8 \gset
SELECT t.enroll(:'K1', '9000003', :'wrong2', '713094') AS e9 \gset
SELECT t.enroll(:'K1', '9000003', :'wrong2', '713094') AS e10 \gset
SELECT t.ok((SELECT fail_n = 4 FROM public.kiosk_pin_invites WHERE user_id = :'A3'), 'štyri chybné pokusy, pozvánka ešte platí');
SELECT t.enroll(:'K1', '9000003', :'wrong2', '713094') AS e11 \gset
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.kiosk_pin_invites WHERE user_id = :'A3'), 'po piatom chybnom pokuse pozvánka zanikla');
SELECT t.enroll(:'K1', '9000003', :'code2', '713094') AS e12 \gset
SELECT t.ok(:'e12'::jsonb = '{"result": "bad_login"}'::jsonb AND NOT EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A3'), 'správny kód po zániku pozvánky už nepomôže');
SELECT t.reset_kiosks();
-- vypršaný kód
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_pin_invite(:'A3') ->> 'code' AS code3 \gset
RESET ROLE;
UPDATE public.kiosk_pin_invites SET expires_at = now() - interval '1 minute' WHERE user_id = :'A3';
SELECT t.enroll(:'K1', '9000003', :'code3', '713094') AS e13 \gset
SELECT t.ok(:'e13'::jsonb = '{"result": "bad_login"}'::jsonb AND NOT EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A3'), 'vypršaný kód sa neprijme');
SELECT t.reset_kiosks();
-- úspech
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_pin_invite(:'A3') ->> 'code' AS code4 \gset
RESET ROLE;
SELECT t.enroll(:'K1', '9000003', :'code4', '713094') AS e14 \gset
SELECT t.ok(:'e14'::jsonb = '{"result": "ok"}'::jsonb, 'správny kód a dobrý PIN: ok');
SELECT t.ok((SELECT count(*) = 1 AND bool_and(pin_hash LIKE '$2%' AND pin_hash <> '713094' AND fail_n = 0 AND locked_until IS NULL AND organization_id = :'org_a') FROM public.kiosk_pins WHERE user_id = :'A3')
        AND NOT EXISTS (SELECT 1 FROM public.kiosk_pin_invites WHERE user_id = :'A3'), 'PIN je uložený ako odtlačok a pozvánka zanikla');
SELECT t.ok((SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.pin_set' AND target = :'A3' AND details ->> 'via' = 'invite')
        AND NOT EXISTS (SELECT 1 FROM public.audit_log WHERE (coalesce(details::text, '') || coalesce(target, '')) LIKE '%713094%' OR (coalesce(details::text, '') || coalesce(target, '')) LIKE '%' || :'code4' || '%'),
            'PIN-ová akcia je v audit_log bez PIN-u a bez kódu');
SELECT t.enroll(:'K1', '9000003', :'code4', '713094') AS e15 \gset
SELECT t.ok(:'e15'::jsonb = '{"result": "bad_login"}'::jsonb, 'použitý kód sa nedá použiť znova');
SELECT t.reset_kiosks();

-- ===== 8. kiosk_pin_login: odpovede, zámok, limit kiosku
-- A3: razenie z aplikácie vypnuté (smie sa prihlásiť PIN-om); A2 zapnuté (nesmie); B2 je v inej organizácii.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.app_punch_set(:'A3', false);
RESET ROLE;
SELECT t.login(:'K1', '12', '713094') ->> 'result' AS l1 \gset
SELECT t.login(:'K1', '9000003', '71309') ->> 'result' AS l2 \gset
SELECT t.ok(:'l1' = 'bad_request' AND :'l2' = 'bad_request', 'zlý tvar vstupu: bad_request');
SELECT count(*) AS pf0 FROM public.audit_log WHERE action = 'kiosk.pin_failed' AND target = :'kid_a' \gset
SELECT t.login(:'K1', '9000099', '713094') AS lu \gset
SELECT t.login(:'K1', '9000003', '713095') AS lw \gset
SELECT t.login(:'K1', '9000001', '713094') AS ln \gset
SELECT t.login(:'K1', '9000002', '482916') AS lp \gset
SELECT t.login(:'K1', '9000002', '715396') AS lx \gset
SELECT t.ok(:'lu'::jsonb = '{"result": "bad_login"}'::jsonb AND :'lw'::jsonb = :'lu'::jsonb AND :'ln'::jsonb = :'lu'::jsonb AND :'lp'::jsonb = :'lu'::jsonb AND :'lx'::jsonb = :'lu'::jsonb,
            'neznáme číslo, zlý PIN, zamestnanec bez PIN-u, zamestnanec so zapnutým razením z aplikácie aj cudzí PIN: tá istá odpoveď');
SELECT t.ok((SELECT fail_n = 1 FROM public.kiosk_pins WHERE user_id = :'A3') AND (SELECT fail_n = 0 FROM public.kiosk_pins WHERE user_id = :'A2')
        AND (SELECT pin_fail_n = 5 FROM public.kiosks WHERE id = :'kid_a'), 'zlý PIN zvýši počítadlo zamestnanca, ostatné neúspechy len počítadlo kiosku');
SELECT t.ok((SELECT count(*) = :'pf0'::int + 5 FROM public.audit_log WHERE action = 'kiosk.pin_failed' AND actor IS NULL AND target = :'kid_a' AND details = '{}'::jsonb), 'neúspech je v audit_log len ako chyba kiosku bez čísla a PIN-u');
SELECT t.login(:'K1', '9000003', '713094') AS lok \gset
SELECT t.ok(:'lok'::jsonb ->> 'result' = 'ok' AND :'lok'::jsonb ->> 'sap_id' = '9000003' AND (:'lok'::jsonb ->> 'login_id')::uuid IS NOT NULL AND jsonb_typeof(:'lok'::jsonb -> 'last_punch') = 'null'
        AND (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(:'lok'::jsonb) k) = ARRAY['expires_at', 'last_punch', 'login_id', 'result', 'sap_id'], 'úspešné prihlásenie: vstupenka, osobné číslo, posledné razenie');
SELECT :'lok'::jsonb ->> 'login_id' AS lid1 \gset
SELECT t.ok((SELECT fail_n = 0 AND locked_until IS NULL FROM public.kiosk_pins WHERE user_id = :'A3'), 'úspech vynuluje počítadlo chýb');
SELECT t.ok((SELECT count(*) = 1 AND bool_and(method = 'pin' AND used_at IS NULL AND kiosk_id = :'kid_a' AND organization_id = :'org_a' AND user_id = :'A3'
                    AND expires_at > now() + interval '60 seconds' AND expires_at <= now() + interval '91 seconds') FROM public.kiosk_logins), 'vstupenka patrí kiosku a zamestnancovi, platí 90 sekúnd');
-- druhé prihlásenie na tom istom kiosku zruší predošlú nepoužitú vstupenku
SELECT t.login(:'K1', '9000003', '713094') ->> 'login_id' AS lid2 \gset
SELECT t.ok(:'lid1' <> :'lid2' AND (SELECT count(*) = 1 FROM public.kiosk_logins WHERE id = :'lid2'::uuid) AND NOT EXISTS (SELECT 1 FROM public.kiosk_logins WHERE id = :'lid1'::uuid), 'nové prihlásenie nahradí predošlú nepoužitú vstupenku');
SELECT t.reset_kiosks();
-- cudzia organizácia: kiosk B nemá prihlásenie PIN-om zapnuté; PIN z B pri kiosku A nikoho neprihlási (bolo vyššie: lx)
SELECT t.ok(t.login(:'KB', '9000002', '715396') ->> 'result' = 'disabled', 'kiosk organizácie bez zapnutého prihlásenia PIN-om dostane disabled');
-- zámok: 5 chýb = 15 minút, správny PIN počas zámku neprejde a počítadlo sa nezvyšuje
SELECT t.login(:'K1', '9000003', '000019') AS z1 \gset
SELECT t.login(:'K1', '9000003', '000019') AS z2 \gset
SELECT t.login(:'K1', '9000003', '000019') AS z3 \gset
SELECT t.login(:'K1', '9000003', '000019') AS z4 \gset
SELECT t.ok((SELECT fail_n = 4 AND locked_until IS NULL FROM public.kiosk_pins WHERE user_id = :'A3'), 'po štyroch chybách ešte nie je zámok');
SELECT t.login(:'K1', '9000003', '000019') AS z5 \gset
SELECT t.ok((SELECT fail_n = 5 AND locked_until > now() + interval '14 minutes' AND locked_until <= now() + interval '15 minutes' FROM public.kiosk_pins WHERE user_id = :'A3')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.pin_locked' AND target = :'A3' AND (details ->> 'failures')::int = 5 AND NOT (details ->> 'until_reset')::boolean), 'po piatej chybe zámok 15 minút a záznam v audit_log');
SELECT t.login(:'K1', '9000003', '713094') AS zok \gset
SELECT t.ok(:'zok'::jsonb = '{"result": "bad_login"}'::jsonb AND (SELECT fail_n = 5 FROM public.kiosk_pins WHERE user_id = :'A3'), 'správny PIN počas zámku neprejde a počítadlo sa nemení');
-- prehľad pre správcu ukáže zámok
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_admin_overview() AS ov_lock \gset
RESET ROLE;
SELECT t.ok(:'ov_lock'::jsonb -> 'pin_locked' = jsonb_build_array(jsonb_build_object('user_id', :'A3', 'until_reset', false)), 'prehľad: A3 je zamknutý do uplynutia času');
-- po uplynutí zámku sa chyby nenulujú: ďalších 5 chýb = ďalších 15 minút
UPDATE public.kiosk_pins SET locked_until = now() - interval '1 second' WHERE user_id = :'A3';
SELECT t.reset_kiosks();
SELECT t.login(:'K1', '9000003', '000019') AS y1 \gset
SELECT t.login(:'K1', '9000003', '000019') AS y2 \gset
SELECT t.login(:'K1', '9000003', '000019') AS y3 \gset
SELECT t.login(:'K1', '9000003', '000019') AS y4 \gset
SELECT t.ok((SELECT fail_n = 9 FROM public.kiosk_pins WHERE user_id = :'A3'), 'po uplynutí zámku počítadlo nezačalo od nuly');
SELECT t.login(:'K1', '9000003', '000019') AS y5 \gset
SELECT t.ok((SELECT fail_n = 10 AND locked_until > now() + interval '14 minutes' FROM public.kiosk_pins WHERE user_id = :'A3')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.pin_locked' AND target = :'A3' AND (details ->> 'failures')::int = 10), 'desiata chyba: ďalší zámok 15 minút');
-- 15 chýb = zámok do zrušenia PIN-u správcom
UPDATE public.kiosk_pins SET locked_until = now() - interval '1 second' WHERE user_id = :'A3';
SELECT t.reset_kiosks();
SELECT t.login(:'K1', '9000003', '000019') AS x1 \gset
SELECT t.login(:'K1', '9000003', '000019') AS x2 \gset
SELECT t.login(:'K1', '9000003', '000019') AS x3 \gset
SELECT t.login(:'K1', '9000003', '000019') AS x4 \gset
SELECT t.login(:'K1', '9000003', '000019') AS x5 \gset
SELECT t.ok((SELECT fail_n = 15 FROM public.kiosk_pins WHERE user_id = :'A3')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.pin_locked' AND target = :'A3' AND (details ->> 'failures')::int = 15 AND (details ->> 'until_reset')::boolean), 'pätnásta chyba: zámok do zrušenia PIN-u');
UPDATE public.kiosk_pins SET locked_until = now() - interval '1 hour' WHERE user_id = :'A3';
SELECT t.reset_kiosks();
SELECT t.login(:'K1', '9000003', '713094') AS xok \gset
SELECT t.ok(:'xok'::jsonb = '{"result": "bad_login"}'::jsonb, 'po 15 chybách správny PIN neprejde ani po uplynutí času');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_admin_overview() AS ov_lock2 \gset
SELECT public.kiosk_pin_reset(:'A3');
RESET ROLE;
SELECT t.ok(:'ov_lock2'::jsonb -> 'pin_locked' = jsonb_build_array(jsonb_build_object('user_id', :'A3', 'until_reset', true)), 'prehľad: A3 je zamknutý do zrušenia PIN-u');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A3') AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.pin_reset' AND target = :'A3' AND details = '{"had_pin": true, "had_invite": false}'::jsonb),
            'zrušenie PIN-u odomkne zamestnanca (riadok zanikol) a zapíše audit');
-- nový PIN cez kód a prihlásenie
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_pin_invite(:'A3') ->> 'code' AS code5 \gset
RESET ROLE;
SELECT t.enroll(:'K1', '9000003', :'code5', '264913') ->> 'result' AS en5 \gset
SELECT t.login(:'K1', '9000003', '264913') ->> 'result' AS lg5 \gset
SELECT t.ok(:'en5' = 'ok' AND :'lg5' = 'ok' AND (SELECT fail_n = 0 FROM public.kiosk_pins WHERE user_id = :'A3'), 'po zrušení PIN-u: nový kód, nový PIN a prihlásenie funguje');
-- limit kiosku: 10 chýb za 10 minút
SELECT t.reset_kiosks();
SELECT t.login(:'K1', '9000098', '264913') AS b1 \gset
SELECT t.login(:'K1', '9000098', '264913') AS b2 \gset
SELECT t.login(:'K1', '9000098', '264913') AS b3 \gset
SELECT t.login(:'K1', '9000098', '264913') AS b4 \gset
SELECT t.login(:'K1', '9000098', '264913') AS b5 \gset
SELECT t.login(:'K1', '9000098', '264913') AS b6 \gset
SELECT t.login(:'K1', '9000098', '264913') AS b7 \gset
SELECT t.login(:'K1', '9000098', '264913') AS b8 \gset
SELECT t.login(:'K1', '9000098', '264913') AS b9 \gset
SELECT count(*) AS pf_pred FROM public.audit_log WHERE action = 'kiosk.pin_failed' AND target = :'kid_a' \gset
SELECT t.login(:'K1', '9000098', '264913') AS b10 \gset
SELECT t.login(:'K1', '9000003', '264913') AS bblock \gset
SELECT t.login(:'K2', '9000003', '264913') ->> 'result' AS bk2 \gset
SELECT t.ok(:'bblock'::jsonb = '{"result": "bad_login"}'::jsonb AND (SELECT pin_fail_n = 10 FROM public.kiosks WHERE id = :'kid_a')
        AND (SELECT count(*) = :'pf_pred'::int + 1 FROM public.audit_log WHERE action = 'kiosk.pin_failed' AND target = :'kid_a'), 'po 10 chybách kiosk odmietne aj správne prihlásenie a ďalšie chyby už nepočíta');
SELECT t.ok(:'bk2' = 'ok', 'limit je na kiosk: druhý kiosk organizácie prihlási');
UPDATE public.kiosks SET pin_fail_since = now() - interval '11 minutes' WHERE id = :'kid_a';
SELECT t.login(:'K1', '9000003', '264913') ->> 'result' AS bafter \gset
SELECT t.ok(:'bafter' = 'ok', 'po uplynutí okna sa kiosk odblokuje');
-- zrušený kiosk
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_revoke(:'kid_a4'::uuid, 'test');
RESET ROLE;
SET ROLE anon;
SELECT t.must_fail(format('SELECT public.kiosk_pin_login(%L, %L, %L)', :'K4', '9000003', '264913'), 'Zariadenie nie je schválené%');
SELECT t.must_fail(format('SELECT public.kiosk_pin_enroll(%L, %L, %L, %L)', :'K4', '9000003', '12345678', '264913'), 'Zariadenie nie je schválené%');
SELECT t.must_fail(format('SELECT public.kiosk_login_punch(%L, gen_random_uuid(), %L, %L, gen_random_uuid())', :'K4', 'WORK', 'IN'), 'Zariadenie nie je schválené%');
SELECT t.must_fail(format('SELECT public.kiosk_login_punch(%L, gen_random_uuid(), %L, %L, gen_random_uuid())', repeat('9', 64), 'WORK', 'IN'), 'Zariadenie nie je schválené%');
RESET ROLE;
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action LIKE 'kiosk.pin%'
              AND (coalesce(target, '') || coalesce(details::text, '')) ~ '(482916|713094|264913|715396|000019|9000003|9000099|9000098)'), 'v audit_log nie je žiadny PIN ani osobné číslo z prihlásení');
SELECT t.reset_kiosks();

-- ===== 9. kiosk_login_punch
SELECT t.login(:'K1', '9000003', '264913') ->> 'login_id' AS p1 \gset
SELECT gen_random_uuid() AS u1 \gset
SELECT t.lpunch(:'K1', :'p1'::uuid, 'WORK', 'IN', :'u1'::uuid) AS pr1 \gset
SELECT t.ok(:'pr1'::jsonb ->> 'result' = 'ok' AND :'pr1'::jsonb ->> 'sap_id' = '9000003', 'razenie po prihlásení PIN-om: ok');
SELECT t.ok((SELECT source = 'terminal' AND device_verification = 'verified' AND kiosk_id = :'kid_a' AND device = 'kiosk: Vchod A · PIN' AND user_id = :'A3' AND code = 'WORK' AND direction = 'IN'
                    AND abs(extract(epoch FROM (client_time - server_time))) < 5 AND device_id IS NULL
               FROM public.punches WHERE client_uuid = :'u1'::uuid), 'razenie je overené z kiosku, čas servera, device s príponou „ · PIN“');
SELECT t.ok(org_transfer.chain_problems_live(ARRAY[:'A3']::uuid[]) = 0 AND (SELECT record_hash ~ '^[0-9a-f]{64}$' AND prev_hash ~ '^[0-9a-f]{64}$' FROM public.punches WHERE client_uuid = :'u1'::uuid), 'hash reťaz je v poriadku');
SELECT t.ok((SELECT used_at IS NOT NULL FROM public.kiosk_logins WHERE id = :'p1'::uuid), 'vstupenka je použitá');
SELECT t.lpunch(:'K1', :'p1'::uuid, 'WORK', 'IN', :'u1'::uuid) AS pr2 \gset
SELECT t.ok(:'pr2'::jsonb ->> 'result' = 'duplicate' AND (:'pr2'::jsonb ->> 'punch_id')::bigint = (SELECT id FROM public.punches WHERE client_uuid = :'u1'::uuid), 'zopakované razenie po výpadku siete: duplicate');
SELECT t.lpunch(:'K1', :'p1'::uuid, 'WORK', 'OUT', gen_random_uuid()) ->> 'result' AS pr3 \gset
SELECT t.ok(:'pr3' = 'not_valid' AND (SELECT count(*) = 2 FROM public.punches WHERE user_id = :'A3'), 'použitá vstupenka na iné razenie: not_valid (A3 má jedno pôvodné a jedno nové razenie)');
-- posledné razenie sa ukáže pri ďalšom prihlásení
SELECT t.login(:'K1', '9000003', '264913') AS p2full \gset
SELECT t.ok(:'p2full'::jsonb -> 'last_punch' ->> 'direction' = 'IN' AND :'p2full'::jsonb -> 'last_punch' ->> 'code' = 'WORK', 'prihlásenie vráti posledné razenie dňa');
SELECT :'p2full'::jsonb ->> 'login_id' AS p2 \gset
-- tvar vstupu a neplatný kód nespotrebujú vstupenku
SELECT t.lpunch(:'K1', :'p2'::uuid, 'WORK', 'X', gen_random_uuid()) ->> 'result' AS q1 \gset
SELECT t.lpunch(:'K1', NULL, 'WORK', 'OUT', gen_random_uuid()) ->> 'result' AS q2 \gset
SELECT t.lpunch(:'K1', :'p2'::uuid, 'NOSUCHCODE', 'OUT', gen_random_uuid()) ->> 'result' AS q3 \gset
SELECT t.lpunch(:'K1', :'p2'::uuid, 'WORK', 'OUT', NULL) ->> 'result' AS q4 \gset
SELECT t.ok(:'q1' = 'bad_request' AND :'q2' = 'bad_request' AND :'q3' = 'bad_code' AND :'q4' = 'bad_request'
        AND (SELECT used_at IS NULL FROM public.kiosk_logins WHERE id = :'p2'::uuid), 'zlý tvar a neplatný kód: odmietnuté, vstupenka ostala');
-- cudzie client_uuid (razenie iného zamestnanca) sa neprijme
SELECT client_uuid AS foreign_uuid FROM public.punches WHERE user_id = :'A2' LIMIT 1 \gset
SELECT t.lpunch(:'K1', :'p2'::uuid, 'WORK', 'OUT', :'foreign_uuid'::uuid) ->> 'result' AS q5 \gset
SELECT t.ok(:'q5' = 'bad_request', 'client_uuid cudzieho razenia sa odmietne');
-- vstupenka z iného kiosku
SELECT t.lpunch(:'K2', :'p2'::uuid, 'WORK', 'OUT', gen_random_uuid()) ->> 'result' AS q6 \gset
SELECT t.ok(:'q6' = 'not_valid' AND (SELECT used_at IS NULL FROM public.kiosk_logins WHERE id = :'p2'::uuid), 'vstupenka patrí len kiosku, ktorý ju vydal');
-- neexistujúca vstupenka
SELECT t.lpunch(:'K1', gen_random_uuid(), 'WORK', 'OUT', gen_random_uuid()) ->> 'result' AS q7 \gset
SELECT t.ok(:'q7' = 'not_valid', 'neznáma vstupenka: not_valid');
-- druhé razenie na dobrej vstupenke (OUT) a sled
SELECT gen_random_uuid() AS u2 \gset
SELECT t.lpunch(:'K1', :'p2'::uuid, 'WORK', 'OUT', :'u2'::uuid) ->> 'result' AS q8 \gset
SELECT t.ok(:'q8' = 'ok' AND (SELECT count(*) = 3 FROM public.punches WHERE user_id = :'A3') AND org_transfer.chain_problems_live(ARRAY[:'A3']::uuid[]) = 0, 'po neplatnom kóde ide tá istá vstupenka znova; reťaz drží');
-- vypršaná vstupenka
SELECT t.login(:'K1', '9000003', '264913') ->> 'login_id' AS p3 \gset
UPDATE public.kiosk_logins SET expires_at = now() - interval '1 second' WHERE id = :'p3'::uuid;
SELECT t.lpunch(:'K1', :'p3'::uuid, 'WORK', 'IN', gen_random_uuid()) ->> 'result' AS q9 \gset
SELECT t.ok(:'q9' = 'expired' AND (SELECT count(*) = 3 FROM public.punches WHERE user_id = :'A3'), 'vypršaná vstupenka: expired, nič sa nezapísalo');
-- uzavretý mesiac
SELECT t.login(:'K1', '9000003', '264913') ->> 'login_id' AS p4 \gset
INSERT INTO public.month_closures (user_id, year, month, closed_by)
SELECT :'A3', extract(year FROM now() AT TIME ZONE 'Europe/Bratislava')::int, extract(month FROM now() AT TIME ZONE 'Europe/Bratislava')::int, :'A1';
SELECT t.lpunch(:'K1', :'p4'::uuid, 'WORK', 'IN', gen_random_uuid()) ->> 'result' AS q10 \gset
DELETE FROM public.month_closures WHERE user_id = :'A3';
SELECT t.ok(:'q10' = 'closed_month' AND (SELECT count(*) = 3 FROM public.punches WHERE user_id = :'A3') AND (SELECT used_at IS NULL FROM public.kiosk_logins WHERE id = :'p4'::uuid), 'uzavretý mesiac: closed_month, vstupenka nespotrebovaná');
-- dlhý názov kiosku: prípona „ · PIN“ sa neodreže
SELECT t.login(:'K3', '9000003', '264913') ->> 'login_id' AS p5 \gset
SELECT gen_random_uuid() AS u5 \gset
SELECT t.lpunch(:'K3', :'p5'::uuid, 'WORK', 'IN', :'u5'::uuid) ->> 'result' AS q11 \gset
SELECT t.ok(:'q11' = 'ok' AND (SELECT length(device) <= 80 AND right(device, 6) = ' · PIN' AND left(device, 7) = 'kiosk: ' AND kiosk_id = :'kid_a3' FROM public.punches WHERE client_uuid = :'u5'::uuid),
            'pri 60-znakovom názve kiosku je device najviac 80 znakov a končí „ · PIN“');
-- iný zamestnanec: A2 má razenie z aplikácie zapnuté a nesmie sa prihlásiť; po zrušení kiosku vstupenka nefunguje
SELECT t.login(:'K1', '9000003', '264913') ->> 'login_id' AS p6 \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_revoke(:'kid_a2'::uuid, 'test');
RESET ROLE;
SELECT t.reset_kiosks();
SELECT t.login(:'K1', '9000002', '482916') ->> 'result' AS q12 \gset
SELECT t.ok(:'q12' = 'bad_login', 'zamestnanec so zapnutým razením z aplikácie sa PIN-om neprihlási');

-- ===== 10. PIN cez kartu zruší otvorený kód; kiosk_pin_reset zruší PIN aj kód
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_pin_reset(:'A3');
SELECT public.kiosk_pin_invite(:'A3') ->> 'code' AS code6 \gset
SELECT public.card_assign(:'cl_a3', :'A3') AS card_a3 \gset
RESET ROLE;
SELECT t.ok((SELECT count(*) = 1 FROM public.kiosk_pin_invites WHERE user_id = :'A3') AND NOT EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A3'), 'A3: PIN zrušený, otvorený kód, karta priradená');
SELECT t.pinset(:'K1', t.fp('A3-karta'), '264913') ->> 'result' AS ps1 \gset
SELECT t.ok(:'ps1' = 'ok' AND NOT EXISTS (SELECT 1 FROM public.kiosk_pin_invites WHERE user_id = :'A3') AND EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A3'), 'PIN nastavený kartou zruší otvorený kód');
SELECT t.tap(:'K1', t.fp('A3-karta')) AS tp5 \gset
SELECT t.ok((:'tp5'::jsonb ->> 'has_pin')::boolean AND :'tp5'::jsonb -> 'last_punch' ->> 'direction' = 'IN', 'kiosk_tap: has_pin = true a posledné razenie po razení PIN-om');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT t.must_fail(format('SELECT public.kiosk_pin_reset(%L)', :'A3'), 'Nemáte oprávnenie');
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.must_fail(format('SELECT public.kiosk_pin_reset(%L)', :'B2'), 'Zamestnanec nemá nastavený kiosk PIN');
SELECT public.kiosk_pin_reset(:'A3');
SELECT t.must_fail(format('SELECT public.kiosk_pin_reset(%L)', :'A3'), 'Zamestnanec nemá nastavený kiosk PIN');
SELECT public.kiosk_pin_invite(:'A3') ->> 'code' AS code7 \gset
SELECT public.kiosk_pin_reset(:'A3');
RESET ROLE;
SELECT t.ok(EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'B2') AND NOT EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A3') AND NOT EXISTS (SELECT 1 FROM public.kiosk_pin_invites WHERE user_id = :'A3')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.pin_reset' AND target = :'A3' AND details = '{"had_pin": false, "had_invite": true}'::jsonb), 'zrušenie kódu bez PIN-u je v poriadku; PIN iného zamestnanca z B ostal');
-- na záver A3 dostane kód a A2 počítadlo chýb (údaje na skúšku prenosu)
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_pin_invite(:'A3') ->> 'code' AS code8 \gset
SELECT public.app_punch_set(:'A2', false);
RESET ROLE;
UPDATE public.kiosk_pins SET fail_n = 2 WHERE user_id = :'A2';

-- ===== 11. prehľad pre správcu
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_admin_overview() AS ova \gset
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.kiosk_admin_overview() AS ovb \gset
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT t.must_fail('SELECT public.kiosk_admin_overview()', 'Nemáte oprávnenie');
RESET ROLE;
SET ROLE anon;
SELECT t.must_fail('SELECT public.kiosk_admin_overview()', 'permission denied%');
RESET ROLE;
SELECT t.ok((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(:'ova'::jsonb) k) = ARRAY['cards', 'kiosks', 'options', 'pin_invites', 'pin_locked', 'pin_users', 'punch_options', 'revoked_cards'],
            'prehľad má staré aj nové polia');
SELECT t.ok((:'ova'::jsonb -> 'options') = '{"pin_login": true, "app_punch_default": true}'::jsonb AND (:'ovb'::jsonb -> 'options') = '{"pin_login": false, "app_punch_default": true}'::jsonb,
            'options: A má zapnuté prihlásenie PIN-om, B predvolené hodnoty bez riadka');
SELECT t.ok((SELECT count(*) = 3 FROM jsonb_array_elements(:'ova'::jsonb -> 'punch_options') e WHERE (e ->> 'app_punch')::boolean IS NOT NULL)
        AND (SELECT (e ->> 'app_punch')::boolean FROM jsonb_array_elements(:'ova'::jsonb -> 'punch_options') e WHERE e ->> 'user_id' = :'A2') IS FALSE
        AND jsonb_array_length(:'ovb'::jsonb -> 'punch_options') = 0, 'punch_options: len riadky organizácie');
SELECT t.ok(jsonb_array_length(:'ova'::jsonb -> 'pin_invites') = 1 AND :'ova'::jsonb -> 'pin_invites' -> 0 ->> 'user_id' = :'A3' AND jsonb_array_length(:'ovb'::jsonb -> 'pin_invites') = 0
        AND jsonb_array_length(:'ova'::jsonb -> 'pin_locked') = 0, 'pin_invites: otvorený kód A3 bez kódu; zámky sú prázdne');
SELECT t.ok(:'ova'::text NOT LIKE '%' || :'code8' || '%' AND :'ova'::text NOT LIKE '%$2%' AND :'ova'::text NOT LIKE '%code_hash%' AND :'ova'::text NOT LIKE '%pin_hash%', 'prehľad neobsahuje kód ani odtlačky');
SELECT t.ok(:'ovb'::text NOT LIKE '%' || :'A3' || '%' AND :'ovb'::text NOT LIKE '%' || :'A2' || '%' AND :'ovb'::text NOT LIKE '%' || :'kid_a' || '%', 'prehľad B neobsahuje nič z organizácie A');
SELECT t.ok(:'ova'::jsonb -> 'pin_users' = jsonb_build_array(:'A2'), 'pin_users: len A2 má PIN');
UPDATE public.kiosk_pins SET locked_until = now() + interval '5 minutes' WHERE user_id = :'A2';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_admin_overview() -> 'pin_locked' AS ov_pl \gset
RESET ROLE;
SELECT t.ok(:'ov_pl'::jsonb = jsonb_build_array(jsonb_build_object('user_id', :'A2', 'until_reset', false)), 'pin_locked ukáže zamknutého A2');
UPDATE public.kiosk_pins SET locked_until = NULL WHERE user_id = :'A2';

-- ===== 12. prenos organizácie
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos pozná všetky tabuľky a stĺpce: ' || array_to_string(org_transfer.uncovered_tables() || org_transfer.import_unclassified(), ', '));
SELECT t.ok((SELECT count(*) = 30 AND count(DISTINCT ord) = 30 FROM org_transfer.spec())
        AND (SELECT v FROM t.stav27 WHERE k = 'spec26') = (SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s WHERE s.ord <= 26), 'spec() má pôvodných 26 riadkov a 4 nové s jednoznačným poradím');
SELECT t.ok((SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.employee_punch_options') > (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.profiles')
        AND (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.kiosk_pin_invites') > (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.profiles')
        AND (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.kiosk_logins') > (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.kiosks')
        AND (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.kiosk_org_options') > (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.organizations'), 'nové tabuľky sa vkladajú po tom, na čo odkazujú');
SELECT t.ok((SELECT v FROM t.stav27 WHERE k = 'refs26') = (SELECT md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r
               WHERE r.rel NOT IN ('public.kiosk_org_options', 'public.employee_punch_options', 'public.kiosk_pin_invites', 'public.kiosk_logins')), 'import_refs() má pôvodné riadky bez zmeny');
SELECT t.ok((SELECT count(*) = 12 FROM org_transfer.import_refs() r WHERE r.rel IN ('public.kiosk_org_options', 'public.employee_punch_options', 'public.kiosk_pin_invites', 'public.kiosk_logins')), 'import_refs() má 12 nových riadkov (každý stĺpec s uuid)');
SELECT t.ok(NOT (org_transfer.drift_cols() -> 'public.kiosks') ? 'last_seen_at' AND NOT (org_transfer.drift_cols() -> 'public.kiosks') ? 'pin_fail_n' AND NOT (org_transfer.drift_cols() -> 'public.kiosks') ? 'pin_fail_since'
        AND (org_transfer.drift_cols() -> 'public.kiosks') ? 'status' AND NOT (org_transfer.drift_cols() -> 'public.kiosk_pins') ? 'fail_n' AND NOT (org_transfer.drift_cols() -> 'public.kiosk_pins') ? 'locked_until'
        AND (org_transfer.drift_cols() -> 'public.kiosk_pins') ? 'pin_hash' AND (org_transfer.drift_cols() -> 'public.employee_punch_options') ? 'app_punch'
        AND NOT (org_transfer.drift_cols() -> 'public.devices') ? 'last_seen_at' AND NOT (org_transfer.drift_cols() -> 'public.devices') ? 'pairing_code', 'drift_cols vynecháva len samovoľné počítadlá');
SELECT t.ok(position('public.kiosk_logins' IN pg_get_functiondef('public.org_export_begin(boolean)'::regprocedure)) > 0 AND position('fp_one(org, ''public.kiosks''' IN pg_get_functiondef('public.org_export_begin(boolean)'::regprocedure)) > 0
        AND position('fp_one(org, ''public.kiosk_pins''' IN pg_get_functiondef('public.org_export_begin(boolean)'::regprocedure)) > 0, 'org_export_begin má opravu odtlačku zmien');
-- export a kontrola zmien
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT (public.org_export_begin(false)) ->> 'transfer_id' AS tid \gset
RESET ROLE;
SELECT t.ok(org_transfer.drift(:'org_a', (SELECT drift_fp FROM org_transfer.transfers WHERE id = :'tid'::uuid)) = '{}'::jsonb, 'hneď po exporte nie sú hlásené žiadne zmeny');
-- samovoľné zmeny: synchronizácia kiosku, chybné prihlásenia, zámok, vstupenka, vypršané pozvánky
SELECT pg_sleep(1.1);
UPDATE public.kiosks SET last_seen_at = now() - interval '1 hour';
SELECT t.sync(:'K1') IS NOT NULL AS synced \gset
SELECT t.login(:'K1', '9000099', '264913') ->> 'result' AS d1 \gset
SELECT t.login(:'K1', '9000002', '000019') ->> 'result' AS d2 \gset
UPDATE public.kiosk_pins SET fail_n = 4, locked_until = now() + interval '1 minute' WHERE user_id = :'A2';
SELECT t.login(:'K1', '9000003', '264913') ->> 'result' AS d3 \gset
INSERT INTO public.kiosk_logins (organization_id, kiosk_id, user_id, method, expires_at) VALUES (:'org_a', :'kid_a', :'A3', 'pin', now() + interval '90 seconds');
SELECT t.ok(org_transfer.drift(:'org_a', (SELECT drift_fp FROM org_transfer.transfers WHERE id = :'tid'::uuid)) = '{}'::jsonb,
            'synchronizácia kiosku, chybné prihlásenia, zámok a vstupenky nie sú zmeny údajov od exportu: ' || org_transfer.drift(:'org_a', (SELECT drift_fp FROM org_transfer.transfers WHERE id = :'tid'::uuid))::text);
-- skutočné zmeny sa hlásia
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.app_punch_set(:'A3', true);
RESET ROLE;
SELECT org_transfer.drift(:'org_a', (SELECT drift_fp FROM org_transfer.transfers WHERE id = :'tid'::uuid)) AS drift1 \gset
SELECT t.ok(:'drift1'::jsonb ? 'public.employee_punch_options' AND NOT :'drift1'::jsonb ? 'public.kiosks' AND NOT :'drift1'::jsonb ? 'public.kiosk_pins', 'zmena voľby zamestnanca sa ohlási, počítadlá nie');
UPDATE public.kiosks SET label = 'Premenovany' WHERE id = :'kid_a';
UPDATE public.kiosk_pins SET pin_hash = pin_hash || 'x' WHERE user_id = :'A2';
SELECT org_transfer.drift(:'org_a', (SELECT drift_fp FROM org_transfer.transfers WHERE id = :'tid'::uuid)) AS drift2 \gset
SELECT t.ok(:'drift2'::jsonb ? 'public.kiosks' AND :'drift2'::jsonb ? 'public.kiosk_pins', 'skutočná zmena kiosku a PIN-u sa ohlási');
UPDATE public.kiosks SET label = 'Vchod A' WHERE id = :'kid_a';
UPDATE public.kiosk_pins SET pin_hash = left(pin_hash, length(pin_hash) - 1) WHERE user_id = :'A2';
-- export nových tabuliek po stránkach
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.org_export_page(:'tid'::uuid, 'public.kiosk_org_options', 0, 100) AS pg1 \gset
SELECT public.org_export_page(:'tid'::uuid, 'public.employee_punch_options', 0, 100) AS pg2 \gset
SELECT public.org_export_page(:'tid'::uuid, 'public.kiosk_pin_invites', 0, 100) AS pg3 \gset
SELECT public.org_export_page(:'tid'::uuid, 'public.kiosk_logins', 0, 100) AS pg4 \gset
SELECT public.org_export_page(:'tid'::uuid, 'public.kiosk_pins', 0, 100) AS pg5 \gset
RESET ROLE;
SELECT t.ok(jsonb_array_length((:'pg1'::jsonb ->> 'rows')::jsonb) = 1 AND jsonb_array_length((:'pg2'::jsonb ->> 'rows')::jsonb) = 3 AND jsonb_array_length((:'pg3'::jsonb ->> 'rows')::jsonb) = 1
        AND jsonb_array_length((:'pg4'::jsonb ->> 'rows')::jsonb) >= 1 AND (:'pg5'::jsonb ->> 'rows')::jsonb -> 0 ? 'fail_n', 'export stránkuje nové tabuľky (a počítadlá kiosk_pins)');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.org_transfer_cancel();
RESET ROLE;

-- ===== 13. nič iné sa nezmenilo, reťaze razení sú v poriadku
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav27 s WHERE s.k LIKE 'def:%'
              AND s.v IS DISTINCT FROM (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'funkcie, ktoré 0027 nemení, sú stále presne pôvodné');
SELECT t.ok(org_transfer.chain_problems_live(ARRAY[:'A2', :'A3', :'B2']::uuid[]) = 0, 'hash reťaze razení sú bez chyby');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos pozná všetko aj na konci');
