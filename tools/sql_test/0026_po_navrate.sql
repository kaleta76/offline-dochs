-- Kontrola po návrate (0026_spat_zachranny.sql): funkcia je vo tvare z 0025 (bez `revoked_cards`), práva a údaje ostali. Spúšťa sa cez tools/sql_test/0026.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
SELECT t.ok(to_regprocedure('public.kiosk_admin_overview()') IS NOT NULL, 'funkcia kiosk_admin_overview ostala');
SELECT t.ok(NOT has_function_privilege('anon', 'public.kiosk_admin_overview()', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_admin_overview()', 'EXECUTE'),
            'práva ostali: anon nie, prihlásený áno');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_admin_overview() AS ov \gset
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT t.must_fail('SELECT public.kiosk_admin_overview()', 'Nemáte oprávnenie');
RESET ROLE;
SELECT t.ok((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(:'ov'::jsonb) k) = ARRAY['cards', 'kiosks', 'pin_users'], 'tvar z 0025: tri kľúče, bez revoked_cards');
SELECT t.ok(jsonb_array_length(:'ov'::jsonb -> 'cards') = 1 AND jsonb_array_length(:'ov'::jsonb -> 'kiosks') = 1, 'doterajšie údaje sa vracajú správne');
SELECT t.ok((SELECT count(*) FROM public.employee_cards WHERE status = 'revoked') >= 105, 'zrušené karty ostali v tabuľke (nič sa nestratilo)');
