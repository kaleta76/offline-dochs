-- Testy migrácie 0025 (prehľad kioskov a kariet pre správcu); spúšťa sa až po nej (tools/sql_test/0025.sh). Zlyhanie ukončí test chybou "TEST ZLYHAL".
-- Príprava používa funkcie z 0024 (kiosk_register, kiosk_approve, kiosk_tap, card_assign, …), takže overuje aj to, že 0025 sedí na skutočné tabuľky.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set B2 'b2000000-0000-4000-8000-000000000002'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set K2 '2222222222222222222222222222222222222222222222222222222222222222'
\set K3 '4444444444444444444444444444444444444444444444444444444444444444'
\set KB '3333333333333333333333333333333333333333333333333333333333333333'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset

-- ===== príprava: kiosky A (Vchod A aktívny, Starý zrušený, tretí čakajúci), kiosk B; karty A2 (jedna zrušená), A3, B2; PIN A2
SET ROLE anon;
SELECT public.kiosk_register(:'K1', 'Vchod A') ->> 'pairing_code' AS pc1 \gset
SELECT public.kiosk_register(:'K2', 'Starý') ->> 'pairing_code' AS pc2 \gset
SELECT public.kiosk_register(:'K3', 'Čakajúci') ->> 'pairing_code' AS pc3 \gset
SELECT public.kiosk_register(:'KB', 'Vchod B') ->> 'pairing_code' AS pcb \gset
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_approve(:'pc1', 'Vchod A') AS kid_a \gset
SELECT public.kiosk_approve(:'pc2', 'Starý') AS kid_old \gset
SELECT public.kiosk_revoke(:'kid_old', 'test');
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
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.card_assign(:'cl_b2', :'B2') AS card_b2 \gset
RESET ROLE;
SET ROLE anon;
SELECT public.kiosk_pin_set(:'K1', t.fp('A2-karta'), '1234') ->> 'result' AS pin_res \gset
RESET ROLE;
SELECT t.ok(:'pin_res' = 'ok', 'príprava: PIN A2 nastavený');
SELECT count(*) AS audit_pred FROM public.audit_log \gset
SELECT card_key AS key_a FROM public.organization_card_keys WHERE organization_id = :'org_a' \gset

-- ===== 1. vlastnosti funkcie
SELECT t.ok((SELECT p.prosecdef AND p.provolatile = 's' AND p.proconfig::text LIKE '%search_path=%' FROM pg_proc p WHERE p.oid = 'public.kiosk_admin_overview()'::regprocedure),
            'SECURITY DEFINER, STABLE, pevný search_path');
SELECT t.ok(NOT has_function_privilege('anon', 'public.kiosk_admin_overview()', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_admin_overview()', 'EXECUTE'),
            'anon ju nevolá, prihlásený áno');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.routine_privileges WHERE routine_schema = 'public' AND routine_name = 'kiosk_admin_overview' AND grantee = 'PUBLIC'),
            'PUBLIC nemá právo');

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
SELECT t.ok((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(:'ov_a'::jsonb) k) = ARRAY['cards', 'kiosks', 'pin_users'], 'presne tri kľúče');
SELECT t.ok(jsonb_array_length(:'ov_a'::jsonb -> 'kiosks') = 2
            AND (SELECT array_agg(e ->> 'label' ORDER BY e ->> 'label') FROM jsonb_array_elements(:'ov_a'::jsonb -> 'kiosks') e) = ARRAY['Starý', 'Vchod A'],
            'kiosky A: aktívny a zrušený, bez čakajúceho a bez kiosku B');
SELECT t.ok((SELECT bool_and((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(e) k) = ARRAY['approved_at', 'id', 'label', 'last_seen_at', 'revoked_at', 'status']) FROM jsonb_array_elements(:'ov_a'::jsonb -> 'kiosks') e),
            'kiosk má presne bezpečné polia');
SELECT t.ok((SELECT e ->> 'status' = 'revoked' AND e ->> 'revoked_at' IS NOT NULL FROM jsonb_array_elements(:'ov_a'::jsonb -> 'kiosks') e WHERE e ->> 'label' = 'Starý')
            AND (SELECT e ->> 'status' = 'active' AND e ->> 'id' = :'kid_a' AND e ->> 'approved_at' IS NOT NULL FROM jsonb_array_elements(:'ov_a'::jsonb -> 'kiosks') e WHERE e ->> 'label' = 'Vchod A'),
            'stavy a identifikátor kiosku');
SELECT t.ok(jsonb_array_length(:'ov_a'::jsonb -> 'cards') = 2
            AND (SELECT array_agg(e ->> 'id' ORDER BY e ->> 'id') FROM jsonb_array_elements(:'ov_a'::jsonb -> 'cards') e) = (SELECT array_agg(x ORDER BY x) FROM unnest(ARRAY[:'card_a2', :'card_a3']) x),
            'karty A: len aktívne (zrušená druhá karta A2 chýba), bez karty B2');
SELECT t.ok((SELECT bool_and((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(e) k) = ARRAY['assigned_at', 'id', 'user_id']) FROM jsonb_array_elements(:'ov_a'::jsonb -> 'cards') e), 'karta má presne bezpečné polia');
SELECT t.ok((:'ov_a'::jsonb -> 'pin_users') = jsonb_build_array(:'A2'::text), 'PIN má len A2');

-- ===== 4. nič citlivé v odpovedi
SELECT t.ok(position(t.fp('A2-karta') IN :'ov_a') = 0 AND position(t.fp('A3-karta') IN :'ov_a') = 0 AND position(t.fp('B2-karta') IN :'ov_a') = 0, 'odpoveď neobsahuje odtlačok karty');
SELECT t.ok(position(:'key_a' IN :'ov_a') = 0, 'odpoveď neobsahuje kľúč organizácie');
SELECT t.ok(position(encode(sha256(convert_to(:'K1', 'UTF8')), 'hex') IN :'ov_a') = 0 AND position(:'K1' IN :'ov_a') = 0, 'odpoveď neobsahuje kľúč zariadenia ani jeho odtlačok');
SELECT t.ok(position(:'pc3' IN :'ov_a') = 0, 'odpoveď neobsahuje párovací kód');
SELECT t.ok(:'ov_a' !~* '(card_fp|device_token|pairing_code|pin_hash|card_key)', 'odpoveď nemá žiadne citlivé názvy polí');

-- ===== 5. cudzia organizácia
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.kiosk_admin_overview() AS ov_b \gset
RESET ROLE;
SELECT t.ok(jsonb_array_length(:'ov_b'::jsonb -> 'kiosks') = 1 AND (:'ov_b'::jsonb -> 'kiosks' -> 0 ->> 'id') = :'kid_b'
            AND jsonb_array_length(:'ov_b'::jsonb -> 'cards') = 1 AND (:'ov_b'::jsonb -> 'cards' -> 0 ->> 'id') = :'card_b2'
            AND (:'ov_b'::jsonb -> 'pin_users') = '[]'::jsonb,
            'B1 vidí len kiosk B, kartu B2 a nikoho s PIN-om');

-- ===== 6. prázdna organizácia dáva prázdne polia, nie NULL
DELETE FROM public.kiosk_pins WHERE organization_id = :'org_b';
DELETE FROM public.employee_cards WHERE organization_id = :'org_b';
DELETE FROM public.card_claims WHERE organization_id = :'org_b';
DELETE FROM public.kiosks WHERE organization_id = :'org_b';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'B1', false);
SELECT public.kiosk_admin_overview() AS ov_b2 \gset
RESET ROLE;
SELECT t.ok((:'ov_b2'::jsonb) = '{"kiosks": [], "cards": [], "pin_users": []}'::jsonb, 'prázdna organizácia: tri prázdne polia');

-- ===== 7. čítanie nič nezapíše
SELECT t.ok((SELECT count(*) FROM public.audit_log) = :audit_pred, 'funkcia nezapisuje do audit_log');

-- ===== 8. stav po priradení karty je hneď vidieť (zoznam sa neukladá do cache)
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_revoke(:'card_a3');
SELECT public.kiosk_admin_overview() AS ov_a2 \gset
RESET ROLE;
SELECT t.ok(jsonb_array_length(:'ov_a2'::jsonb -> 'cards') = 1 AND (:'ov_a2'::jsonb -> 'cards' -> 0 ->> 'id') = :'card_a2', 'po zrušení karty zoznam obsahuje už len jednu');
