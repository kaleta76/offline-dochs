-- Kontrola po opätovnom nasadení 0030 po návrate: funkcie sú znova na mieste, nikto nie je neaktívny, deaktivácia a aktivácia fungujú. Spúšťa sa cez tools/sql_test/0030.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
SELECT t.ok((SELECT count(*) = 5 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('employee_set_active', 'employee_active_summary', 'employee_inactive_list', 'employee_active_check', 'punches_active_guard'))
        AND EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'b_punches_active_guard'), 'päť funkcií a spúšťač sú znova na mieste');
SELECT t.ok(has_function_privilege('authenticated', 'public.employee_set_active(uuid, boolean)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.employee_set_active(uuid, boolean)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.employee_active_check(uuid, boolean)', 'EXECUTE')
        AND NOT has_column_privilege('authenticated', 'public.profiles', 'deactivated_at', 'SELECT'), 'práva sú znova rovnaké');
SELECT t.ok((SELECT count(*) = 0 FROM public.profiles WHERE deactivated_at IS NOT NULL) AND t.il(:'A1') = '[]'::jsonb, 'po návrate a novom nasadení nie je nikto neaktívny (zoznam sa návratom stratil)');
-- úplný cyklus: deaktivácia → karta odmietnutá → aktivácia → karta funguje
SELECT t.sw(:'A1', :'A6', false) ->> 'changed' AS c1 \gset
SELECT gen_random_uuid() AS cu1 \gset
SELECT gen_random_uuid() AS cu2 \gset
SELECT t.reset_kiosks();
SELECT t.kp(:'K1', t.fp('A6-karta'), 'WORK', 'IN', :'cu1', now()) ->> 'result' AS r1 \gset
SELECT t.sw(:'A1', :'A6', true) ->> 'changed' AS c2 \gset
SELECT t.kp(:'K1', t.fp('A6-karta'), 'WORK', 'OUT', :'cu2', now()) ->> 'result' AS r2 \gset
SELECT t.ok(:'c1' = 'true' AND :'r1' = 'card_not_valid' AND :'c2' = 'true' AND :'r2' = 'ok' AND (SELECT banned_until IS NULL FROM auth.users WHERE id = :'A6'), 'po opätovnom nasadení: deaktivácia odmietne kartu, aktivácia ju vráti');
