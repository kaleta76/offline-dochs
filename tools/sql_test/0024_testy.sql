-- Testy migrácie 0024 (model kiosku); spúšťa sa až po nej (tools/sql_test/0024.sh). Každé zlyhanie ukončí test chybou "TEST ZLYHAL".
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set B2 'b2000000-0000-4000-8000-000000000002'
-- kľúče zariadení kioskov (v teste vymyslené; skutočné sú náhodné a nikam sa nezapisujú)
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set K2 '2222222222222222222222222222222222222222222222222222222222222222'
\set KB '3333333333333333333333333333333333333333333333333333333333333333'
\set KX 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset

-- ===== 0. migrácia nezmenila nič, čo sa meniť nemalo
SELECT t.ok((SELECT count(*) FROM t.pred p JOIN public.punches x USING (id)
              WHERE x.prev_hash IS NOT DISTINCT FROM p.prev_hash AND x.record_hash IS NOT DISTINCT FROM p.record_hash
                AND x.device_id IS NOT DISTINCT FROM p.device_id AND x.device_verification = p.device_verification AND x.kiosk_id IS NULL) = 4,
            'staré razenia a ich hashe sa nesmú zmeniť');
SELECT t.ok((SELECT md5(string_agg(pg_get_functiondef(p.oid), '|' ORDER BY pg_get_functiondef(p.oid))) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              WHERE n.nspname = 'public' AND p.proname IN ('register_device', 'approve_device', 'revoke_device', 'confirm_unverified_punch'))
            = (SELECT v FROM t.stav WHERE k = 'dev_fn'), 'funkcie zariadení zamestnancov sa nesmú zmeniť');
SELECT t.ok((SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
               FROM pg_policies WHERE schemaname = 'public' AND tablename = 'punches') = (SELECT v FROM t.stav WHERE k = 'pol'), 'politiky na punches sa nesmú zmeniť');
SELECT t.ok((SELECT md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name))
               FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name = 'punches' AND column_name <> 'kiosk_id')
            = (SELECT v FROM t.stav WHERE k = 'grants'), 'práva na ostatné stĺpce punches sa nesmú zmeniť');
SELECT t.ok(md5(pg_get_functiondef('public.punches_chain()'::regprocedure)) <> (SELECT v FROM t.stav WHERE k = 'chain_fn'), 'punches_chain sa má zmeniť');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0, 'prenos pozná všetky tabuľky: ' || array_to_string(org_transfer.uncovered_tables(), ', '));
SELECT t.ok(cardinality(org_transfer.import_unclassified()) = 0, 'import pozná všetky odkazy: ' || array_to_string(org_transfer.import_unclassified(), ', '));
SELECT t.ok((SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.kiosks') < (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.punches')
        AND (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.kiosks') < (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.card_claims')
        AND (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.profiles') < (SELECT s.ord FROM org_transfer.spec() s WHERE s.rel = 'public.employee_cards'),
            'poradie vkladania: kiosky pred razeniami a nárokmi, profily pred kartami');
SELECT t.ok((SELECT count(DISTINCT ord) = count(*) FROM org_transfer.spec()), 'poradie v spec() je jednoznačné');
SELECT t.ok(position('WHEN ''kiosk'' THEN ''public.kiosks''' IN pg_get_functiondef('public.org_import_check(uuid)'::regprocedure)) > 0, 'org_import_check pozná druh „kiosk“');
SELECT t.ok(NOT (org_transfer.drift_cols() -> 'public.kiosks') ? 'last_seen_at' AND (org_transfer.drift_cols() -> 'public.kiosks') ? 'status'
            AND (org_transfer.drift_cols() -> 'public.devices') ? 'status' AND NOT (org_transfer.drift_cols() -> 'public.devices') ? 'last_seen_at',
            'drift_cols: kiosks.last_seen_at sa nesleduje, ostatné stĺpce áno');

-- ===== 1. oprávnenia (to, čo klient nesmie)
SELECT t.ok(NOT has_table_privilege('anon', 'public.kiosks', 'SELECT') AND NOT has_table_privilege('anon', 'public.employee_cards', 'SELECT')
        AND NOT has_table_privilege('anon', 'public.organization_card_keys', 'SELECT') AND NOT has_table_privilege('anon', 'public.card_claims', 'SELECT')
        AND NOT has_table_privilege('anon', 'public.kiosk_pins', 'SELECT'), 'anon nečíta žiadnu tabuľku kiosku');
SELECT t.ok(NOT has_table_privilege('authenticated', 'public.organization_card_keys', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.card_claims', 'SELECT'),
            'authenticated nečíta kľúč organizácie ani nároky');
SELECT t.ok(NOT has_table_privilege('authenticated', 'public.kiosks', 'INSERT') AND NOT has_table_privilege('authenticated', 'public.kiosks', 'UPDATE')
        AND NOT has_table_privilege('authenticated', 'public.kiosks', 'DELETE') AND NOT has_table_privilege('authenticated', 'public.employee_cards', 'INSERT')
        AND NOT has_table_privilege('authenticated', 'public.employee_cards', 'UPDATE') AND NOT has_table_privilege('authenticated', 'public.kiosk_pins', 'INSERT')
        AND NOT has_table_privilege('authenticated', 'public.kiosk_pins', 'UPDATE'), 'authenticated nezapisuje do tabuliek kiosku');
SELECT t.ok(NOT has_column_privilege('authenticated', 'public.kiosks', 'device_token_hash', 'SELECT') AND NOT has_column_privilege('authenticated', 'public.kiosks', 'pairing_code', 'SELECT')
        AND NOT has_column_privilege('authenticated', 'public.employee_cards', 'card_fp', 'SELECT') AND NOT has_column_privilege('authenticated', 'public.kiosk_pins', 'pin_hash', 'SELECT'),
            'odtlačky kľúča, kódu, karty a PIN-u klient nečíta');
SELECT t.ok(has_function_privilege('anon', 'public.kiosk_punch(text, text, text, text, uuid, timestamptz)', 'EXECUTE')
        AND has_function_privilege('anon', 'public.kiosk_register(text, text)', 'EXECUTE') AND has_function_privilege('anon', 'public.kiosk_sync(text)', 'EXECUTE')
        AND has_function_privilege('anon', 'public.kiosk_tap(text, text)', 'EXECUTE') AND has_function_privilege('anon', 'public.kiosk_pin_set(text, text, text)', 'EXECUTE'),
            'kiosk_* sú volateľné bez prihlásenia');
SELECT t.ok(NOT has_function_privilege('anon', 'public.kiosk_approve(text, text)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.card_assign(text, uuid)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.card_revoke(uuid)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.kiosk_revoke(uuid, text)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.kiosk_pin_reset(uuid)', 'EXECUTE'), 'správcovské funkcie anon nevolá');
SELECT t.ok(NOT has_function_privilege('anon', 'public.kiosk_by_key(text)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.kiosk_by_key(text)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.kiosk_admin_org()', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.kiosk_touch(uuid)', 'EXECUTE'),
            'pomocné funkcie nikto z klientov nevolá');
SELECT t.ok((SELECT bool_and(p.prosecdef AND p.proconfig IS NOT NULL AND EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c LIKE 'search_path=%'))
               FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              WHERE n.nspname = 'public' AND (p.proname LIKE 'kiosk\_%' OR p.proname LIKE 'card\_%')), 'každá funkcia kiosku je SECURITY DEFINER s pevným search_path');

-- ===== 2. párovanie kiosku
SET ROLE anon;
SELECT t.must_fail('SELECT * FROM public.kiosks', 'permission denied%');
SELECT t.must_fail('SELECT public.kiosk_register(''kratky'')', 'Neplatný kľúč zariadenia');
SELECT t.must_fail('SELECT public.kiosk_register(NULL)', 'Neplatný kľúč zariadenia');
SELECT public.kiosk_register(:'K1', 'Vchod A') ->> 'pairing_code' AS pc1 \gset
SELECT public.kiosk_register(:'K1', 'Vchod A') ->> 'pairing_code' AS pc1b \gset
SELECT public.kiosk_register(:'K1')->>'status' AS st1 \gset
RESET ROLE;
SELECT t.ok(:'pc1' ~ '^[0-9]{6}$' AND :'pc1' = :'pc1b' AND :'st1' = 'pending', 'registrácia vráti šesťmiestny kód a je opakovateľná');
SELECT t.ok((SELECT count(*) FROM public.kiosks WHERE organization_id IS NULL AND status = 'pending') = 1, 'jeden čakajúci kiosk');
SELECT t.ok((SELECT device_token_hash FROM public.kiosks) = encode(sha256(convert_to(:'K1', 'UTF8')), 'hex') AND NOT EXISTS (SELECT 1 FROM public.kiosks WHERE device_token_hash = :'K1'),
            'ukladá sa len odtlačok kľúča');
-- čakajúci, neznámy aj zlý kľúč dávajú rovnakú chybu a nič neprezradia
SET ROLE anon;
SELECT t.ok(t.err(format('SELECT public.kiosk_sync(%L)', :'K1')) = t.err(format('SELECT public.kiosk_sync(%L)', :'KX')) AND t.err(format('SELECT public.kiosk_sync(%L)', :'KX')) LIKE '28000 %',
            'čakajúci a neznámy kiosk: rovnaká chyba');
SELECT t.ok(t.err('SELECT public.kiosk_sync(''x'')') = t.err(format('SELECT public.kiosk_sync(%L)', :'KX')), 'neplatný tvar kľúča: rovnaká chyba');
SELECT t.ok(t.err(format('SELECT public.kiosk_punch(%L, %L, ''WORK'', ''IN'', gen_random_uuid(), now())', :'K1', t.fp('x'))) LIKE '28000 %', 'čakajúci kiosk nerazí');
SELECT t.must_fail(format('SELECT public.kiosk_approve(%L, ''x'')', :'pc1'), 'permission denied%');
RESET ROLE;

-- schválenie: zamestnanec nie, správca áno, zlý kód sa počíta do limitu
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT t.must_fail(format('SELECT public.kiosk_approve(%L, ''Vchod A'')', :'pc1'), 'Nemáte oprávnenie');
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.must_fail(format('SELECT public.kiosk_approve(%L, '' '')', :'pc1'), 'Názov kiosku musí mať%');
SELECT t.ok(public.kiosk_approve('000000', 'Vchod A') IS NULL, 'zlý kód vráti NULL');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'kiosk.approve_failed' AND actor = :'A1') = 1, 'neúspešný pokus sa zapíše');
SELECT public.kiosk_approve(:'pc1', 'Vchod A') AS kid_a \gset
RESET ROLE;
SELECT t.ok((SELECT status = 'active' AND organization_id = :'org_a' AND label = 'Vchod A' AND approved_by = :'A1' AND pairing_code IS NULL FROM public.kiosks WHERE id = :'kid_a'), 'kiosk je schválený pre organizáciu A');
SELECT t.ok((SELECT count(*) FROM public.organization_card_keys WHERE organization_id = :'org_a') = 1, 'vznikol kľúč organizácie A');
SELECT card_key AS key_a FROM public.organization_card_keys WHERE organization_id = :'org_a' \gset
SELECT t.ok(:'key_a' ~ '^[0-9a-f]{64}$', 'kľúč organizácie má 64 hexa znakov');
-- po schválení registrácia vráti stav bez kódu
SET ROLE anon;
SELECT public.kiosk_register(:'K1') AS reg_after \gset
RESET ROLE;
SELECT t.ok((:'reg_after'::jsonb ->> 'status') = 'active' AND (:'reg_after'::jsonb -> 'pairing_code') = 'null'::jsonb, 'schválený kiosk dostane stav active bez kódu');

-- limit neúspešných pokusov: 10 za hodinu
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_approve('000001', 'x') FROM generate_series(1, 9);
SELECT t.must_fail('SELECT public.kiosk_approve(''000002'', ''x'')', 'Príliš veľa neúspešných pokusov%');
RESET ROLE;
DELETE FROM public.audit_log WHERE action = 'kiosk.approve_failed';

-- druhý kiosk organizácie A a kiosk organizácie B
SET ROLE anon;
SELECT public.kiosk_register(:'K2', 'Zadný vchod') ->> 'pairing_code' AS pc2 \gset
SELECT public.kiosk_register(:'KB', 'Vchod B') ->> 'pairing_code' AS pcb \gset
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_approve(:'pc2', 'Zadný vchod') AS kid_a2 \gset
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.kiosk_approve(:'pcb', 'Vchod B') AS kid_b \gset
-- čítanie: správca vidí kiosky svojej organizácie, nie cudzie; zamestnanec nič
SELECT t.ok((SELECT count(*) FROM public.kiosks) = 1 AND (SELECT label FROM public.kiosks) = 'Vchod B', 'B1 vidí len kiosk B');
SELECT t.must_fail('SELECT device_token_hash FROM public.kiosks', 'permission denied%');
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.ok((SELECT count(*) FROM public.kiosks) = 2, 'A1 vidí oba kiosky A');
SELECT t.must_fail(format('SELECT public.kiosk_revoke(%L, ''x'')', :'kid_b'), 'Kiosk neexistuje alebo už nie je aktívny');
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT t.ok((SELECT count(*) FROM public.kiosks) = 0, 'zamestnanec nevidí kiosky');
RESET ROLE;
SELECT t.ok((SELECT count(*) FROM public.organization_card_keys) = 2 AND (SELECT card_key FROM public.organization_card_keys WHERE organization_id = :'org_a') = :'key_a',
            'kľúč A sa druhým kioskom nezmenil, B má vlastný');

-- ===== 3. synchronizácia
SET ROLE anon;
SELECT public.kiosk_sync(:'K1') AS sync0 \gset
RESET ROLE;
SELECT t.ok((:'sync0'::jsonb ->> 'card_key') = :'key_a' AND (:'sync0'::jsonb -> 'cards') = '[]'::jsonb AND (:'sync0'::jsonb ->> 'label') = 'Vchod A'
        AND (:'sync0'::jsonb ->> 'server_time') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$', 'sync: kľúč organizácie, prázdny zoznam, čas servera');
SELECT t.ok((SELECT last_seen_at IS NOT NULL FROM public.kiosks WHERE id = :'kid_a'), 'sync zapíše last_seen_at');

-- ===== 4. neznáma karta a priradenie
SET ROLE anon;
SELECT public.kiosk_tap(:'K1', t.fp('A2-karta')) AS tap1 \gset
SELECT public.kiosk_tap(:'K1', t.fp('A2-karta')) AS tap1b \gset
SELECT t.must_fail(format('SELECT public.kiosk_tap(%L, ''zle'')', :'K1'), 'Neplatný odtlačok karty');
RESET ROLE;
SELECT t.ok((:'tap1'::jsonb ->> 'known') = 'false' AND (:'tap1'::jsonb ->> 'claim_code') ~ '^[0-9]{6}$' AND (:'tap1'::jsonb ->> 'claim_code') = (:'tap1b'::jsonb ->> 'claim_code'),
            'neznáma karta dostane kód a opakované priloženie ten istý');
SELECT (:'tap1'::jsonb ->> 'claim_code') AS claim_a2 \gset
SELECT t.ok((SELECT count(*) FROM public.card_claims) = 1 AND NOT EXISTS (SELECT 1 FROM public.audit_log WHERE details::text LIKE '%' || t.fp('A2-karta') || '%'), 'jeden nárok a odtlačok karty nie je v audite');
-- strop 10 otvorených nárokov na kiosk
SET ROLE anon;
SELECT public.kiosk_tap(:'K1', t.fp('hromada-' || g)) FROM generate_series(1, 9) g;
SELECT t.must_fail(format('SELECT public.kiosk_tap(%L, %L)', :'K1', t.fp('hromada-10')), 'Príliš veľa nepriradených kariet%');
RESET ROLE;
UPDATE public.card_claims SET expires_at = now() - interval '1 minute' WHERE card_fp <> t.fp('A2-karta');
SET ROLE anon;
SELECT public.kiosk_tap(:'K1', t.fp('hromada-10')) ->> 'claim_code' AS claim_x \gset
RESET ROLE;
SELECT t.ok((SELECT count(*) FROM public.card_claims) = 2, 'vypršané nároky sa upratali');

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT t.must_fail(format('SELECT public.card_assign(%L, %L)', :'claim_a2', :'A2'), 'Nemáte oprávnenie');
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.must_fail(format('SELECT public.card_assign(%L, %L)', :'claim_a2', :'B2'), 'Zamestnanec neexistuje v tejto organizácii');
SELECT t.must_fail(format('SELECT public.card_assign(%L, %L)', '000000', :'A2'), 'Kód neplatí alebo vypršal%');
SELECT public.card_assign(:'claim_a2', :'A2') AS card_a2 \gset
SELECT t.must_fail(format('SELECT public.card_assign(%L, %L)', :'claim_a2', :'A2'), 'Kód neplatí alebo vypršal%');
RESET ROLE;
SELECT t.ok((SELECT user_id = :'A2' AND organization_id = :'org_a' AND status = 'active' AND card_fp = t.fp('A2-karta') AND assigned_by = :'A1' FROM public.employee_cards WHERE id = :'card_a2'), 'karta priradená A2');
SELECT t.ok((SELECT status = 'assigned' AND assigned_to = :'A2' FROM public.card_claims WHERE code = :'claim_a2'), 'nárok je označený ako priradený');
SELECT t.ok((SELECT details ->> 'card_id' = :'card_a2' AND target = :'A2' FROM public.audit_log WHERE action = 'card.assigned') AND NOT EXISTS (SELECT 1 FROM public.audit_log WHERE details::text LIKE '%' || t.fp('A2-karta') || '%'),
            'audit priradenia bez odtlačku karty');
-- druhá karta A2, tretia už nie; karta A3
SET ROLE anon;
SELECT public.kiosk_tap(:'K1', t.fp('A2-druha')) ->> 'claim_code' AS claim_a2b \gset
SELECT public.kiosk_tap(:'K1', t.fp('A2-tretia')) ->> 'claim_code' AS claim_a2c \gset
SELECT public.kiosk_tap(:'K1', t.fp('A3-karta')) ->> 'claim_code' AS claim_a3 \gset
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_assign(:'claim_a2b', :'A2') AS card_a2b \gset
SELECT t.must_fail(format('SELECT public.card_assign(%L, %L)', :'claim_a2c', :'A2'), 'Zamestnanec má už dve aktívne karty%');
SELECT public.card_assign(:'claim_a3', :'A3') AS card_a3 \gset
RESET ROLE;
-- jedna aktívna karta = jeden zamestnanec v organizácii; tá istá karta v organizácii B je iná vec
SELECT t.must_fail(format('INSERT INTO public.employee_cards (organization_id, user_id, card_fp) VALUES (%L, %L, %L)', :'org_a', :'A3', t.fp('A2-karta')), '%employee_cards_active_fp%');
SELECT t.ok((SELECT count(*) FROM public.employee_cards WHERE status = 'active') = 3, 'tri aktívne karty');

-- čítanie kariet: zamestnanec len svoje, správca všetky vo svojej organizácii, cudzia organizácia nič
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT t.ok((SELECT count(*) FROM public.employee_cards) = 2 AND NOT EXISTS (SELECT 1 FROM public.employee_cards WHERE user_id <> :'A2'), 'A2 vidí len svoje karty');
SELECT t.must_fail('SELECT card_fp FROM public.employee_cards', 'permission denied%');
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.ok((SELECT count(*) FROM public.employee_cards) = 3, 'A1 vidí karty organizácie');
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT t.ok((SELECT count(*) FROM public.employee_cards) = 0, 'B1 nevidí karty A');
SELECT t.must_fail(format('SELECT public.card_revoke(%L)', :'card_a3'), 'Karta neexistuje alebo je už zrušená');
RESET ROLE;

-- sync po priradení: odtlačok a osobné číslo, žiadne mená
SET ROLE anon;
SELECT public.kiosk_sync(:'K1') AS sync1 \gset
SELECT public.kiosk_sync(:'KB') AS sync_b \gset
SELECT public.kiosk_tap(:'K1', t.fp('A2-karta')) AS tap_known \gset
RESET ROLE;
SELECT t.ok(jsonb_array_length(:'sync1'::jsonb -> 'cards') = 3 AND (:'sync1'::jsonb -> 'cards') @> jsonb_build_array(jsonb_build_object('fp', t.fp('A2-karta'), 'sap_id', '9000002')),
            'sync vráti 3 karty s osobným číslom');
SELECT t.ok(:'sync1' NOT LIKE '%a2@test%' AND :'sync1' NOT LIKE '%' || :'A2' || '%', 'sync neobsahuje e-mail ani identifikátor účtu');
SELECT t.ok((:'sync_b'::jsonb -> 'cards') = '[]'::jsonb AND (:'sync_b'::jsonb ->> 'card_key') <> :'key_a', 'kiosk B nevidí karty ani kľúč organizácie A');
SELECT t.ok((:'tap_known'::jsonb ->> 'known') = 'true' AND (:'tap_known'::jsonb ->> 'sap_id') = '9000002' AND (:'tap_known'::jsonb -> 'last_punch') = 'null'::jsonb,
            'známa karta: osobné číslo, bez razenia dnes je last_punch prázdne');

-- ===== 5. razenie z kiosku
SELECT gen_random_uuid() AS u1 \gset
SELECT gen_random_uuid() AS u2 \gset
SET ROLE anon;
SELECT public.kiosk_punch(:'K1', t.fp('A2-karta'), 'WORK', 'IN', :'u1', now() - interval '1 minute') AS r1 \gset
SELECT public.kiosk_punch(:'K1', t.fp('A2-karta'), 'WORK', 'IN', :'u1', now() - interval '1 minute') AS r1b \gset
SELECT public.kiosk_punch(:'K2', t.fp('A2-karta'), 'WORK', 'IN', :'u1', now() - interval '1 minute') AS r1c \gset
SELECT public.kiosk_punch(:'K1', t.fp('A2-karta'), 'WORK', 'OUT', :'u2', now()) AS r2 \gset
RESET ROLE;
SELECT t.ok((:'r1'::jsonb ->> 'result') = 'ok' AND (:'r1'::jsonb ->> 'sap_id') = '9000002' AND (:'r1'::jsonb ->> 'punch_id') ~ '^[0-9]+$', 'razenie z kiosku prijaté');
SELECT t.ok((:'r1b'::jsonb ->> 'result') = 'duplicate' AND (:'r1b'::jsonb ->> 'punch_id') = (:'r1'::jsonb ->> 'punch_id'), 'opakovanie vráti duplicate, nezapíše nič nové');
SELECT t.ok((:'r1c'::jsonb ->> 'result') = 'bad_request', 'cudzí client_uuid z iného kiosku sa neprezradí');
SELECT t.ok((SELECT count(*) FROM public.punches WHERE client_uuid = :'u1') = 1, 'jedno razenie pre client_uuid');
SELECT t.ok((SELECT kiosk_id = :'kid_a' AND device_verification = 'verified' AND device_id IS NULL AND source = 'terminal' AND device = 'kiosk: Vchod A' AND user_id = :'A2'
                     AND device_token IS NULL AND prev_hash IS NOT NULL AND record_hash ~ '^[0-9a-f]{64}$'
               FROM public.punches WHERE client_uuid = :'u1'), 'stĺpce razenia z kiosku');
-- hash reťaze sa počíta rovnakým vzorcom ako vždy (device_id je prázdny)
SELECT t.ok((SELECT p.record_hash = encode(sha256(convert_to(p.prev_hash || '|' || p.user_id || '|' || p.code || '|' || p.direction || '|' ||
                 to_char(p.client_time AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '|' || to_char(p.server_time AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '|' || p.client_uuid, 'UTF8')), 'hex')
               FROM public.punches p WHERE p.client_uuid = :'u1'), 'hash razenia z kiosku zodpovedá pôvodnému vzorcu');
SELECT t.ok((SELECT p2.prev_hash = p1.record_hash FROM public.punches p1, public.punches p2 WHERE p1.client_uuid = :'u1' AND p2.client_uuid = :'u2'), 'reťaz nadväzuje');
SELECT t.ok(org_transfer.chain_problems_live(ARRAY[:'A1', :'A2', :'A3', :'B2']::uuid[]) = 0, 'reťaz nemá chyby');
SELECT t.ok((SELECT drift_minutes BETWEEN 0 AND 2 FROM public.punches WHERE client_uuid = :'u1'), 'odchýlka hodín sa počíta zo serverového času');
SET ROLE anon;
SELECT public.kiosk_tap(:'K1', t.fp('A2-karta')) AS tap_after \gset
RESET ROLE;
SELECT t.ok((:'tap_after'::jsonb -> 'last_punch' ->> 'direction') = 'OUT' AND (:'tap_after'::jsonb -> 'last_punch' ->> 'code') = 'WORK', 'známa karta ukáže posledné razenie dňa');

-- odmietnutia: výsledok, nie výnimka
SET ROLE anon;
SELECT t.ok((public.kiosk_punch(:'K1', t.fp('neznama'), 'WORK', 'IN', gen_random_uuid(), now()) ->> 'result') = 'unknown_card', 'neznáma karta');
SELECT t.ok((public.kiosk_punch(:'K1', t.fp('A2-karta'), 'NEEXISTUJE', 'IN', gen_random_uuid(), now()) ->> 'result') = 'bad_code', 'zlý kód');
SELECT t.ok((public.kiosk_punch(:'K1', t.fp('A2-karta'), 'WORK', 'SIDEWAYS', gen_random_uuid(), now()) ->> 'result') = 'bad_request', 'zlý smer');
SELECT t.ok((public.kiosk_punch(:'K1', 'zle', 'WORK', 'IN', gen_random_uuid(), now()) ->> 'result') = 'bad_request', 'zlý odtlačok');
SELECT t.ok((public.kiosk_punch(:'K1', t.fp('A2-karta'), 'WORK', 'IN', gen_random_uuid(), now() - interval '15 days') ->> 'result') = 'bad_time', 'príliš staré razenie');
SELECT t.ok((public.kiosk_punch(:'K1', t.fp('A2-karta'), 'WORK', 'IN', gen_random_uuid(), now() + interval '1 hour') ->> 'result') = 'bad_time', 'razenie z budúcnosti');
SELECT t.ok((public.kiosk_punch(:'K1', t.fp('A2-karta'), 'WORK', 'IN', NULL, now()) ->> 'result') = 'bad_request', 'chýbajúce client_uuid');
RESET ROLE;
-- kiosk organizácie B s kartou organizácie A
SET ROLE anon;
SELECT t.ok((public.kiosk_punch(:'KB', t.fp('A2-karta'), 'WORK', 'IN', gen_random_uuid(), now()) ->> 'result') = 'unknown_card', 'kiosk B nerazí kartou organizácie A');
RESET ROLE;
SELECT t.ok((SELECT count(*) FROM public.punches WHERE kiosk_id IS NOT NULL) = 2, 'z kiosku sú len dve razenia');

-- uzavretý mesiac: odmietnutie s auditom, nič sa nezapíše (karta A3 musí platiť už pred 10 dňami)
UPDATE public.employee_cards SET assigned_at = now() - interval '20 days' WHERE id = :'card_a3';
INSERT INTO public.month_closures (user_id, year, month, closed_by)
SELECT :'A3', extract(year FROM now() - interval '10 days')::int, extract(month FROM now() - interval '10 days')::int, :'A1';
SELECT gen_random_uuid() AS u3 \gset
SET ROLE anon;
SELECT public.kiosk_punch(:'K1', t.fp('A3-karta'), 'WORK', 'IN', :'u3', now() - interval '10 days') AS r3 \gset
SELECT public.kiosk_punch(:'K1', t.fp('A3-karta'), 'WORK', 'IN', :'u3', now() - interval '10 days') AS r3b \gset
RESET ROLE;
SELECT t.ok((:'r3'::jsonb ->> 'result') = 'closed_month' AND (:'r3b'::jsonb ->> 'result') = 'closed_month', 'uzavretý mesiac sa odmietne');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'u3'), 'odmietnuté razenie sa nezapíše');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'kiosk.punch_rejected' AND actor = :'A3' AND details ->> 'reason' = 'closed_month' AND details ->> 'client_uuid' = :'u3') = 1,
            'odmietnutie sa zapíše do auditu raz');
DELETE FROM public.month_closures WHERE user_id = :'A3';

-- zrušená karta: platí pre razenie z doby pred zrušením, nie po ňom
UPDATE public.employee_cards SET assigned_at = now() - interval '2 days' WHERE id = :'card_a2b';
SELECT gen_random_uuid() AS u4 \gset
SELECT gen_random_uuid() AS u5 \gset
SELECT gen_random_uuid() AS u6 \gset
SET ROLE anon;
SELECT public.kiosk_tap(:'K1', t.fp('A2-druha')) AS tap_b2 \gset
RESET ROLE;
SELECT t.ok((:'tap_b2'::jsonb ->> 'known') = 'true', 'druhá karta A2 je známa');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_revoke(:'card_a2b');
SELECT t.must_fail(format('SELECT public.card_revoke(%L)', :'card_a2b'), 'Karta neexistuje alebo je už zrušená');
RESET ROLE;
SET ROLE anon;
SELECT public.kiosk_punch(:'K1', t.fp('A2-druha'), 'WORK', 'IN', :'u4', now() - interval '1 hour') AS r4 \gset
SELECT public.kiosk_punch(:'K1', t.fp('A2-druha'), 'WORK', 'IN', :'u5', now() + interval '1 minute') AS r5 \gset
SELECT public.kiosk_tap(:'K1', t.fp('A2-druha')) AS tap_revoked \gset
RESET ROLE;
SELECT t.ok((:'r4'::jsonb ->> 'result') = 'ok', 'razenie z doby pred zrušením karty sa prijme (offline kiosk)');
SELECT t.ok((:'r5'::jsonb ->> 'result') = 'card_not_valid', 'razenie po zrušení karty sa odmietne');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'kiosk.punch_rejected' AND actor = :'A2' AND details ->> 'reason' = 'card_not_valid') = 1, 'odmietnutie zrušenej karty sa zapíše');
SELECT t.ok((:'tap_revoked'::jsonb ->> 'known') = 'false', 'zrušená karta je pre kiosk neznáma (dá sa priradiť znova)');
SELECT t.ok(NOT (:'tap_revoked'::jsonb) ? 'sap_id', 'zrušená karta neprezradí osobné číslo');
-- zrušená karta sa už nedostane do zoznamu pre kiosk
SET ROLE anon;
SELECT public.kiosk_sync(:'K1') AS sync2 \gset
RESET ROLE;
SELECT t.ok(jsonb_array_length(:'sync2'::jsonb -> 'cards') = 2, 'v zozname po zrušení ostávajú 2 karty');
-- ten istý odtlačok sa dá po zrušení priradiť inému zamestnancovi; staré razenia ostávajú pri pôvodnom držiteľovi
SELECT (:'tap_revoked'::jsonb ->> 'claim_code') AS claim_re \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_assign(:'claim_re', :'A3') AS card_a3b \gset
RESET ROLE;
UPDATE public.employee_cards SET assigned_at = now() - interval '1 minute' WHERE id = :'card_a3b';
SELECT gen_random_uuid() AS u7 \gset
SELECT gen_random_uuid() AS u8 \gset
SET ROLE anon;
SELECT public.kiosk_punch(:'K1', t.fp('A2-druha'), 'WORK', 'IN', :'u7', now() - interval '1 hour') AS r7 \gset
SELECT public.kiosk_punch(:'K1', t.fp('A2-druha'), 'WORK', 'OUT', :'u8', now()) AS r8 \gset
RESET ROLE;
SELECT t.ok((SELECT user_id = :'A2' FROM public.punches WHERE client_uuid = :'u7') AND (SELECT user_id = :'A3' FROM public.punches WHERE client_uuid = :'u8'),
            'razenie pred zrušením patrí pôvodnému držiteľovi, po novom priradení novému');

-- ===== 6. klient nemôže označiť razenie za kioskové
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT gen_random_uuid() AS u9 \gset
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source, kiosk_id, device_verification)
VALUES (:'u9', :'A2', 'WORK', 'IN', now(), 'terminal', :'kid_a', 'verified');
SELECT t.ok((SELECT kiosk_id IS NULL AND device_verification = 'unverified' AND device_id IS NULL FROM public.punches WHERE client_uuid = :'u9'),
            'vlastný zápis s kiosk_id: kiosk_id sa vynuluje a razenie je neoverené');
UPDATE public.punches SET kiosk_id = :'kid_a', device_verification = 'verified' WHERE client_uuid = :'u9';
SELECT t.ok((SELECT kiosk_id IS NULL AND device_verification = 'unverified' FROM public.punches WHERE client_uuid = :'u9'), 'UPDATE razenia nič nezmení (nie je politika)');
RESET ROLE;
-- spúšťač: neplatná alebo cudzia hodnota dochs.kiosk_id je chyba (kiosk_punch ju nastavuje len po overení)
SELECT set_config('dochs.kiosk_id', :'kid_b', false);
SELECT t.must_fail(format('INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), %L, ''WORK'', ''IN'', now(), ''terminal'')', :'A2'),
                   'Kiosk nie je platný pre organizáciu zamestnanca');
SELECT set_config('dochs.kiosk_id', 'nie-uuid', false);
SELECT t.must_fail(format('INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), %L, ''WORK'', ''IN'', now(), ''terminal'')', :'A2'),
                   'Neplatný kiosk');
SELECT set_config('dochs.kiosk_id', '', false);
-- zrušený kiosk nepustí ani razenie, ani synchronizáciu; chyba je rovnaká ako pri neznámom kľúči
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_revoke(:'kid_a2', 'strata');
SELECT t.must_fail(format('SELECT public.kiosk_revoke(%L, ''x'')', :'kid_a2'), 'Kiosk neexistuje alebo už nie je aktívny');
RESET ROLE;
SET ROLE anon;
SELECT t.ok(t.err(format('SELECT public.kiosk_sync(%L)', :'K2')) = t.err(format('SELECT public.kiosk_sync(%L)', :'KX')), 'zrušený kiosk: rovnaká chyba ako neznámy');
SELECT t.ok(t.err(format('SELECT public.kiosk_punch(%L, %L, ''WORK'', ''IN'', gen_random_uuid(), now())', :'K2', t.fp('A2-karta'))) LIKE '28000 %', 'zrušený kiosk nerazí');
SELECT public.kiosk_register(:'K2') ->> 'status' AS st_rev \gset
RESET ROLE;
SELECT t.ok(:'st_rev' = 'revoked', 'zrušený kiosk sa pri registrácii dozvie stav');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'kiosk.revoked' AND target = :'kid_a2') = 1, 'zrušenie kiosku je v audite');

-- ===== 7. PIN
SET ROLE anon;
SELECT public.kiosk_pin_set(:'K1', t.fp('A2-karta'), '1234') ->> 'result' AS pin1 \gset
SELECT public.kiosk_pin_set(:'K1', t.fp('A2-karta'), '9999') ->> 'result' AS pin2 \gset
SELECT public.kiosk_pin_set(:'K1', t.fp('A3-karta'), 'abc') ->> 'result' AS pin3 \gset
SELECT public.kiosk_pin_set(:'K1', t.fp('neznama'), '1234') ->> 'result' AS pin4 \gset
SELECT public.kiosk_pin_set(:'K1', t.fp('A3-karta'), '12345678') ->> 'result' AS pin5 \gset
RESET ROLE;
SELECT t.ok(:'pin1' = 'ok' AND :'pin2' = 'already_set' AND :'pin3' = 'bad_pin' AND :'pin4' = 'unknown_card' AND :'pin5' = 'ok', 'PIN: ok, už nastavený, zlý tvar, neznáma karta');
SELECT t.ok((SELECT pin_hash LIKE '$2%' AND pin_hash <> '1234' FROM public.kiosk_pins WHERE user_id = :'A2'), 'PIN je uložený ako soľený bcrypt');
SELECT t.ok((SELECT count(DISTINCT pin_hash) FROM public.kiosk_pins) = 2, 'každý PIN má vlastnú soľ');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT t.ok((SELECT count(*) FROM public.kiosk_pins) = 1, 'A2 vidí len vlastný záznam o PIN-e');
SELECT t.must_fail('SELECT pin_hash FROM public.kiosk_pins', 'permission denied%');
SELECT t.must_fail(format('SELECT public.kiosk_pin_reset(%L)', :'A2'), 'Nemáte oprávnenie');
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT t.ok((SELECT count(*) FROM public.kiosk_pins) = 0, 'B1 nevidí PIN-y organizácie A');
SELECT t.must_fail(format('SELECT public.kiosk_pin_reset(%L)', :'A2'), 'Zamestnanec nemá nastavený kiosk PIN');
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.ok((SELECT count(*) FROM public.kiosk_pins) = 2, 'A1 vidí PIN-y svojej organizácie (bez odtlačku)');
SELECT public.kiosk_pin_reset(:'A2');
RESET ROLE;
SELECT t.ok((SELECT count(*) FROM public.kiosk_pins WHERE user_id = :'A2') = 0, 'PIN zrušený správcom');
-- PIN ako samostatná hodnota: náhodné UUID v podrobnostiach môže „1234“ obsahovať a test by občas zlyhal
SELECT t.ok('{"pin": "1234"}' ~ '(^|[^0-9a-f-])(1234|12345678)([^0-9a-f-]|$)' AND '{"id": "5c123400-0000-4000-8000-000000000000"}' !~ '(^|[^0-9a-f-])(1234|12345678)([^0-9a-f-]|$)', 'vzor nájde PIN a nie časť UUID');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE details::text ~ '(^|[^0-9a-f-])(1234|12345678)([^0-9a-f-]|$)|\$2[aby]\$'), 'audit neobsahuje PIN ani jeho odtlačok');

-- ===== 8. limity párovania
SET ROLE anon;
SELECT public.kiosk_register(repeat('c', 62) || lpad(to_hex(g), 2, '0')) FROM generate_series(16, 33) g;
RESET ROLE;
SELECT t.ok((SELECT count(*) FROM public.kiosks WHERE status = 'pending') = 18, 'čakajúce kiosky (18 nových): ' || (SELECT count(*) FROM public.kiosks WHERE status = 'pending'));
SET ROLE anon;
SELECT public.kiosk_register(repeat('9', 62) || '01');
SELECT public.kiosk_register(repeat('9', 62) || '02');
SELECT t.must_fail(format('SELECT public.kiosk_register(%L)', repeat('9', 62) || '03'), 'Príliš veľa čakajúcich kioskov%');
RESET ROLE;
-- vypršaný čakajúci kiosk dostane nový kód, po hodine sa zmaže
UPDATE public.kiosks SET pairing_expires_at = now() - interval '2 hours' WHERE status = 'pending' AND device_token_hash <> encode(sha256(convert_to(repeat('9', 62) || '01', 'UTF8')), 'hex');
SET ROLE anon;
SELECT public.kiosk_register(repeat('9', 62) || '01') ->> 'pairing_code' AS pc_new \gset
RESET ROLE;
SELECT t.ok((SELECT count(*) FROM public.kiosks WHERE status = 'pending') = 1 AND :'pc_new' ~ '^[0-9]{6}$', 'staré čakajúce kiosky sa upratali');
-- prístup ku kľúču organizácie, nárokom a kódom len cez definer funkcie
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT t.must_fail('SELECT * FROM public.organization_card_keys', 'permission denied%');
SELECT t.must_fail('SELECT * FROM public.card_claims', 'permission denied%');
SELECT t.must_fail('SELECT public.kiosk_by_key(''x'')', 'permission denied%');
RESET ROLE;

-- ===== 9. zrušenie testovacej organizácie odstráni aj údaje kiosku; organizácia B ostane
SELECT count(*) AS b_kiosks FROM public.kiosks WHERE organization_id = :'org_b' \gset
UPDATE public.organizations SET is_test = true WHERE id = :'org_a';
SELECT public.purge_organization(:'org_a');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.kiosks WHERE organization_id = :'org_a') AND NOT EXISTS (SELECT 1 FROM public.employee_cards WHERE organization_id = :'org_a')
        AND NOT EXISTS (SELECT 1 FROM public.organization_card_keys WHERE organization_id = :'org_a') AND NOT EXISTS (SELECT 1 FROM public.card_claims WHERE organization_id = :'org_a')
        AND NOT EXISTS (SELECT 1 FROM public.kiosk_pins WHERE organization_id = :'org_a') AND NOT EXISTS (SELECT 1 FROM public.punches WHERE user_id IN (:'A1', :'A2', :'A3')),
            'zrušenie organizácie A odstránilo kiosky, karty, kľúč, nároky, PIN-y aj razenia');
SELECT t.ok((SELECT count(*) FROM public.kiosks WHERE organization_id = :'org_b') = :b_kiosks AND :b_kiosks = 1 AND EXISTS (SELECT 1 FROM public.organization_card_keys WHERE organization_id = :'org_b'),
            'organizácia B ostala nedotknutá');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos pozná všetko aj na konci');
