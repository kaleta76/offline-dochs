-- Testy migrácie 0026 (zrušené karty v prehľade kioskov); spúšťa sa až po nej (tools/sql_test/0026.sh). Zlyhanie ukončí test chybou "TEST ZLYHAL".
-- Príprava používa funkcie z 0024 (kiosk_register, kiosk_approve, kiosk_tap, card_assign, card_revoke, …), takže overuje aj to, že 0026 sedí na skutočné tabuľky.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set B2 'b2000000-0000-4000-8000-000000000002'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set KB '3333333333333333333333333333333333333333333333333333333333333333'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset

-- ===== príprava: kiosk A a kiosk B; karty A2 (aktívna), A2 druhá (zrušená ako prvá), A3 (zrušená neskôr), B2 (zrušená); PIN A2
SET ROLE anon;
SELECT public.kiosk_register(:'K1', 'Vchod A') ->> 'pairing_code' AS pc1 \gset
SELECT public.kiosk_register(:'KB', 'Vchod B') ->> 'pairing_code' AS pcb \gset
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_approve(:'pc1', 'Vchod A') AS kid_a \gset
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.kiosk_approve(:'pcb', 'Vchod B') AS kid_b \gset
RESET ROLE;
SET ROLE anon;
SELECT public.kiosk_tap(:'K1', t.fp('A2-karta')) ->> 'claim_code' AS cl_a2 \gset
SELECT public.kiosk_tap(:'K1', t.fp('A2-druha')) ->> 'claim_code' AS cl_a2b \gset
SELECT public.kiosk_tap(:'K1', t.fp('A3-karta')) ->> 'claim_code' AS cl_a3 \gset
SELECT public.kiosk_tap(:'KB', t.fp('B2-karta')) ->> 'claim_code' AS cl_b2 \gset
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_assign(:'cl_a2', :'A2') AS card_a2 \gset
SELECT public.card_assign(:'cl_a2b', :'A2') AS card_a2b \gset
SELECT public.card_assign(:'cl_a3', :'A3') AS card_a3 \gset
SELECT public.card_revoke(:'card_a2b');
SELECT pg_sleep(0.05);
SELECT public.card_revoke(:'card_a3');
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.card_assign(:'cl_b2', :'B2') AS card_b2 \gset
SELECT public.card_revoke(:'card_b2');
RESET ROLE;
SET ROLE anon;
SELECT public.kiosk_pin_set(:'K1', t.fp('A2-karta'), '1234') ->> 'result' AS pin_res \gset
RESET ROLE;
SELECT t.ok(:'pin_res' = 'ok', 'príprava: PIN A2 nastavený');
SELECT count(*) AS audit_pred FROM public.audit_log \gset
SELECT card_key AS key_a FROM public.organization_card_keys WHERE organization_id = :'org_a' \gset

-- ===== 1. vlastnosti funkcie sa nezmenili
SELECT t.ok((SELECT p.prosecdef AND p.provolatile = 's' AND p.proconfig::text LIKE '%search_path=%' FROM pg_proc p WHERE p.oid = 'public.kiosk_admin_overview()'::regprocedure),
            'SECURITY DEFINER, STABLE, pevný search_path');
SELECT t.ok(NOT has_function_privilege('anon', 'public.kiosk_admin_overview()', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_admin_overview()', 'EXECUTE'),
            'anon ju nevolá, prihlásený áno');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.routine_privileges WHERE routine_schema = 'public' AND routine_name = 'kiosk_admin_overview' AND grantee = 'PUBLIC'),
            'PUBLIC nemá právo');
SELECT t.ok((SELECT count(*) FROM pg_proc WHERE proname = 'kiosk_admin_overview' AND pronamespace = 'public'::regnamespace) = 1, 'existuje jediná funkcia (žiadne preťaženie)');

-- ===== 2. kto ju smie volať
SET ROLE anon;
SELECT t.must_fail('SELECT public.kiosk_admin_overview()', 'permission denied%');
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT t.must_fail('SELECT public.kiosk_admin_overview()', 'Nemáte oprávnenie');
SELECT set_config('request.jwt.claim.sub', '', false);
SELECT t.must_fail('SELECT public.kiosk_admin_overview()', 'Prihlásenie je potrebné');
RESET ROLE;

-- ===== 3. obsah pre správcu organizácie A
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_admin_overview() AS ov_a \gset
RESET ROLE;
SELECT t.ok((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(:'ov_a'::jsonb) k) = ARRAY['cards', 'kiosks', 'pin_users', 'revoked_cards'], 'presne štyri kľúče');
SELECT t.ok(jsonb_array_length(:'ov_a'::jsonb -> 'kiosks') = 1 AND (:'ov_a'::jsonb -> 'kiosks' -> 0 ->> 'id') = :'kid_a', 'kiosky A bez zmeny');
SELECT t.ok(jsonb_array_length(:'ov_a'::jsonb -> 'cards') = 1 AND (:'ov_a'::jsonb -> 'cards' -> 0 ->> 'id') = :'card_a2'
            AND (SELECT bool_and((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(e) k) = ARRAY['assigned_at', 'id', 'user_id']) FROM jsonb_array_elements(:'ov_a'::jsonb -> 'cards') e),
            'cards: len aktívna karta a rovnaké polia ako v 0025');
SELECT t.ok(:'ov_a'::jsonb -> 'pin_users' = jsonb_build_array(:'A2'::text), 'PIN má len A2');
SELECT t.ok(jsonb_array_length(:'ov_a'::jsonb -> 'revoked_cards') = 2
            AND (:'ov_a'::jsonb -> 'revoked_cards' -> 0 ->> 'id') = :'card_a3' AND (:'ov_a'::jsonb -> 'revoked_cards' -> 1 ->> 'id') = :'card_a2b',
            'revoked_cards: obe zrušené karty A, naposledy zrušená prvá, bez karty B2 a bez aktívnej karty');
SELECT t.ok((SELECT bool_and((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(e) k) = ARRAY['assigned_at', 'id', 'revoked_at', 'user_id']) FROM jsonb_array_elements(:'ov_a'::jsonb -> 'revoked_cards') e),
            'zrušená karta má presne bezpečné polia');
SELECT t.ok((SELECT bool_and(e ->> 'revoked_at' IS NOT NULL AND e ->> 'assigned_at' IS NOT NULL) FROM jsonb_array_elements(:'ov_a'::jsonb -> 'revoked_cards') e)
            AND (:'ov_a'::jsonb -> 'revoked_cards' -> 0 ->> 'user_id') = :'A3' AND (:'ov_a'::jsonb -> 'revoked_cards' -> 1 ->> 'user_id') = :'A2',
            'časy a zamestnanci zrušených kariet');

-- ===== 4. nič citlivé v odpovedi
SELECT t.ok(position(t.fp('A2-karta') IN :'ov_a') = 0 AND position(t.fp('A2-druha') IN :'ov_a') = 0 AND position(t.fp('A3-karta') IN :'ov_a') = 0
            AND position(t.fp('B2-karta') IN :'ov_a') = 0, 'odpoveď neobsahuje odtlačok žiadnej karty (ani zrušenej)');
SELECT t.ok(position(:'key_a' IN :'ov_a') = 0, 'odpoveď neobsahuje kľúč organizácie');
SELECT t.ok(position(:'K1' IN :'ov_a') = 0 AND position(encode(sha256(convert_to(:'K1', 'UTF8')), 'hex') IN :'ov_a') = 0, 'odpoveď neobsahuje kľúč zariadenia ani jeho odtlačok');
SELECT t.ok(:'ov_a' !~* '(card_fp|device_token|pairing_code|pin_hash|card_key)', 'odpoveď nemá žiadne citlivé názvy polí');

-- ===== 5. cudzia organizácia
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.kiosk_admin_overview() AS ov_b \gset
RESET ROLE;
SELECT t.ok(jsonb_array_length(:'ov_b'::jsonb -> 'revoked_cards') = 1 AND (:'ov_b'::jsonb -> 'revoked_cards' -> 0 ->> 'id') = :'card_b2'
            AND jsonb_array_length(:'ov_b'::jsonb -> 'cards') = 0 AND position(:'card_a3' IN :'ov_b') = 0 AND position(:'card_a2b' IN :'ov_b') = 0,
            'B1 vidí len svoju zrušenú kartu B2, nie karty organizácie A');

-- ===== 6. najviac 100 zrušených kariet, od naposledy zrušenej
INSERT INTO public.employee_cards (organization_id, user_id, card_fp, status, assigned_at, revoked_at)
SELECT :'org_a', :'A2', encode(sha256(convert_to('hromadna-' || g, 'UTF8')), 'hex'), 'revoked', now() - interval '1 day', now() + g * interval '1 second'
  FROM generate_series(1, 105) g;
SELECT id AS najnovsia FROM public.employee_cards WHERE organization_id = :'org_a' AND status = 'revoked' ORDER BY revoked_at DESC, id LIMIT 1 \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_admin_overview() AS ov_a3 \gset
RESET ROLE;
SELECT t.ok((SELECT count(*) FROM public.employee_cards WHERE organization_id = :'org_a' AND status = 'revoked') = 107, 'príprava: v tabuľke je 107 zrušených kariet');
SELECT t.ok(jsonb_array_length(:'ov_a3'::jsonb -> 'revoked_cards') = 100 AND (:'ov_a3'::jsonb -> 'revoked_cards' -> 0 ->> 'id') = :'najnovsia',
            'revoked_cards: najviac 100, na prvom mieste naposledy zrušená');
SELECT t.ok((SELECT bool_and((a ->> 'revoked_at')::timestamptz >= (b ->> 'revoked_at')::timestamptz)
               FROM (SELECT e AS a, lead(e) OVER (ORDER BY o) AS b FROM jsonb_array_elements(:'ov_a3'::jsonb -> 'revoked_cards') WITH ORDINALITY x(e, o)) s WHERE b IS NOT NULL),
            'revoked_cards je zoradené od najnovšie zrušenej');
SELECT t.ok(jsonb_array_length(:'ov_a3'::jsonb -> 'cards') = 1, 'aktívne karty ostali nedotknuté');

-- ===== 7. prázdna organizácia dáva prázdne polia, nie NULL
DELETE FROM public.kiosk_pins WHERE organization_id = :'org_b';
DELETE FROM public.employee_cards WHERE organization_id = :'org_b';
DELETE FROM public.card_claims WHERE organization_id = :'org_b';
DELETE FROM public.kiosks WHERE organization_id = :'org_b';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.kiosk_admin_overview() AS ov_b2 \gset
RESET ROLE;
SELECT t.ok((:'ov_b2'::jsonb) = '{"kiosks": [], "cards": [], "revoked_cards": [], "pin_users": []}'::jsonb, 'prázdna organizácia: štyri prázdne polia');

-- ===== 8. čítanie nič nezapíše
SELECT t.ok((SELECT count(*) FROM public.audit_log) = :audit_pred, 'funkcia nezapisuje do audit_log');
