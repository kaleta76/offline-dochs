-- Kontrola po opätovnom nasadení 0031 po návrate: päť funkcií je znova na mieste s rovnakými právami a fungujú; žiadosti spred návratu sa berú ako duplicity.
-- Spúšťa sa cez tools/sql_test/0031.sh.
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
SELECT max(v) FILTER (WHERE k = 'm_prev') AS m_prev, max(v) FILTER (WHERE k = 'pid_a2') AS pid_a2 FROM t.i31 \gset
SELECT t.ok((SELECT count(*) = 5 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('kiosk_month', 'kiosk_month_settings', 'kiosk_month_plan', 'kiosk_correction_request', 'kiosk_void_request')),
            'päť funkcií je znova na mieste');
SELECT t.ok(has_function_privilege('anon', 'public.kiosk_month(text, text, uuid, date)', 'EXECUTE') AND has_function_privilege('anon', 'public.kiosk_correction_request(text, text, uuid, jsonb, text)', 'EXECUTE')
        AND has_function_privilege('anon', 'public.kiosk_void_request(text, text, uuid, bigint, text)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.kiosk_month_settings(uuid, uuid, date)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.kiosk_month_plan(uuid, uuid, date)', 'EXECUTE'),
            'práva sú znova rovnaké');
SELECT t.km(:'K1', t.fp('A2-karta'), NULL, :'m_prev') AS j \gset
SELECT t.ok(:'j'::jsonb ->> 'result' = 'ok' AND :'j'::jsonb -> 'pending_voids' = jsonb_build_array(:pid_a2::bigint), 'Môj mesiac po opätovnom nasadení funguje a vidí čakajúcu žiadosť spred návratu');
SELECT t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10))), 'Zabudnutý príchod') ->> 'result' AS dup \gset
SELECT t.ok(:'dup' = 'duplicate', 'žiadosť spred návratu je po opätovnom nasadení duplicita (údaje sa návratom nestratili)');
SELECT t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 8))), 'Zabudnutý príchod') ->> 'result' AS nova \gset
SELECT t.ok(:'nova' = 'ok' AND (SELECT count(*) = 5 FROM public.corrections WHERE user_id = :'A6' AND status = 'pending'), 'nová žiadosť o opravu po opätovnom nasadení prejde (3 spred návratu + zabudnuté razenie z kontroly po návrate + nová)');
