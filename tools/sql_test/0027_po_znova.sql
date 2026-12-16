-- Kontrola po opätovnom nasadení 0027 po návrate: všetko je znova na mieste a funguje. Spúšťa sa cez tools/sql_test/0027.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
SELECT t.ok(to_regclass('public.kiosk_org_options') IS NOT NULL AND to_regclass('public.employee_punch_options') IS NOT NULL AND to_regclass('public.kiosk_pin_invites') IS NOT NULL
        AND to_regclass('public.kiosk_logins') IS NOT NULL, 'tabuľky sú znova');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AND (SELECT count(*) = 30 FROM org_transfer.spec()), 'prenos pozná všetko');
SELECT t.ok(NOT (t.sync(:'K1') ->> 'pin_login')::boolean, 'sync znova vracia pin_login (nové tabuľky sú prázdne, takže false)');
SELECT t.ok(position('public.kiosk_logins' IN pg_get_functiondef('public.org_export_begin(boolean)'::regprocedure)) > 0, 'org_export_begin je znova opravený');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.kiosk_org_options_set(NULL, true);
SELECT public.app_punch_set(:'A3', false);
SELECT public.kiosk_admin_overview() AS ov \gset
SELECT public.kiosk_pin_reset(:'A3');
SELECT public.kiosk_pin_invite(:'A3') ->> 'code' AS code \gset
RESET ROLE;
SELECT t.ok((:'ov'::jsonb -> 'options' ->> 'pin_login')::boolean AND jsonb_array_length(:'ov'::jsonb -> 'punch_options') = 1 AND NOT (:'ov'::jsonb -> 'punch_options' -> 0 ->> 'app_punch')::boolean, 'prehľad po opätovnom nasadení: voľba organizácie a voľba A3');
SELECT t.enroll(:'K1', '9000003', :'code', '264913') ->> 'result' AS en \gset
SELECT t.login(:'K1', '9000003', '264913') AS lg \gset
SELECT t.ok(:'en' = 'ok' AND :'lg'::jsonb ->> 'result' = 'ok', 'po opätovnom nasadení: kód, PIN a prihlásenie funguje');
SELECT t.lpunch(:'K1', (:'lg'::jsonb ->> 'login_id')::uuid, 'WORK', 'OUT', gen_random_uuid()) ->> 'result' AS lp \gset
SELECT t.ok(:'lp' = 'ok' AND org_transfer.chain_problems_live(ARRAY[:'A3']::uuid[]) = 0, 'razenie po prihlásení funguje a reťaz drží');
