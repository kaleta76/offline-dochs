-- Kontrola po opätovnom nasadení 0026 po návrate: funkcia znova vracia zrušené karty. Spúšťa sa cez tools/sql_test/0026.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_admin_overview() AS ov \gset
SELECT set_config('request.jwt.claim.sub', :'A2', false);
SELECT t.must_fail('SELECT public.kiosk_admin_overview()', 'Nemáte oprávnenie');
RESET ROLE;
SELECT t.ok((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(:'ov'::jsonb) k) = ARRAY['cards', 'kiosks', 'pin_users', 'revoked_cards'], 'štyri kľúče po opätovnom nasadení');
SELECT t.ok(jsonb_array_length(:'ov'::jsonb -> 'revoked_cards') = 100 AND jsonb_array_length(:'ov'::jsonb -> 'cards') = 1, 'po opätovnom nasadení vráti správne údaje');
