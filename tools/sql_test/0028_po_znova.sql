-- Kontrola po opätovnom nasadení 0028 po návrate: všetko je znova na mieste a funguje. Spúšťa sa cez tools/sql_test/0028.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
SELECT t.ok(to_regclass('public.kiosk_offline_rejects') IS NOT NULL AND (SELECT count(*) = 0 FROM public.kiosk_offline_rejects), 'tabuľka je znova (prázdna)');
SELECT t.ok((SELECT count(*) = 6 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
              AND p.proname IN ('kiosk_offline_pin_punch', 'kiosk_unverified_list', 'kiosk_unverified_act', 'kiosk_forgot_request', 'kiosk_identify', 'kiosk_correction_insert')), 'šesť funkcií je znova');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AND (SELECT count(*) = 31 FROM org_transfer.spec()), 'prenos pozná všetko');
SELECT t.ok(NOT has_function_privilege('anon', 'public.kiosk_offline_pin_punch(text, text, text, text, text, uuid, timestamptz)', 'EXECUTE')
        AND has_function_privilege('service_role', 'public.kiosk_offline_pin_punch(text, text, text, text, text, uuid, timestamptz)', 'EXECUTE'), 'práva sú znova rovnaké');
-- skúška: zlý aj správny PIN dá po opätovnom nasadení rovnakú odpoveď a správny vytvorí razenie
SELECT gen_random_uuid() AS ua \gset
SELECT gen_random_uuid() AS ub \gset
SELECT t.opp(:'K1', '9000003', '000019', 'WORK', 'IN', :'ua', now() - interval '2 minutes') AS ra \gset
SELECT t.opp(:'K1', '9000002', '482916', 'WORK', 'OUT', :'ub', now() - interval '1 minute') AS rb \gset
SELECT t.ok(:'ra'::jsonb = '{"result": "accepted"}'::jsonb AND :'rb'::jsonb = :'ra'::jsonb AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'ub'::uuid)
        AND NOT EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = :'ua'::uuid) AND org_transfer.chain_problems_live(ARRAY[:'A2']::uuid[]) = 0, 'po opätovnom nasadení: správny PIN vytvorí razenie, zlý nie, odpoveď rovnaká');
SELECT t.ulist(:'K1', t.fp('A2-karta'), NULL) ->> 'result' AS ul \gset
SELECT t.ok(:'ul' = 'ok', 'zoznam nepotvrdených razení funguje');
