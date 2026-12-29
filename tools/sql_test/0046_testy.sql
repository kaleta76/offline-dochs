-- Testy migrácie 0046 (tools/sql_test/0046.sh). A1 správca, A7 vedúci zamestnanca A10, A2 cudzí vedúci, B1 správca inej organizácie. Osobné čísla sú vymyslené.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
UPDATE public.profiles SET sap_id = '9000010' WHERE id = :'A10';
CREATE FUNCTION t.im6(who uuid, d jsonb, dry boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; r := public.import_hr_data(d, dry); RESET ROLE; RETURN r; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;
CREATE FUNCTION t.hr6(who uuid, u uuid, m date) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; r := public.settings_for_month(m, u); RESET ROLE; RETURN r -> 'hr'; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;

SELECT jsonb_build_object('schema_version', 1, 'closures_version', '2026.12.10.0800', 'organization_id', :'org_a', 'closures', '[]'::jsonb,
  'overtime_orders', jsonb_build_object('from_month', '2026-11', 'to_month', '2026-12', 'days', '[
    {"personnel_number":"9000010","date":"2026-11-30"},{"personnel_number":"9000010","date":"2026-12-01"},
    {"personnel_number":"9000010","date":"2026-12-31"},{"personnel_number":"9000098","date":"2026-12-01"}]'::jsonb),
  'counts', '{"closures":0,"counted_punches":0,"overtime_order_days":4}'::jsonb) AS doc \gset

SELECT t.ok((SELECT string_agg(split_part(s.k, '(', 1), ',' ORDER BY s.k) FROM t.stav46 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  = 'hr_month_data,import_hr_data,org_transfer.import_refs,org_transfer.spec', 'zmenili sa len vymenované funkcie');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav46 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'práva doterajších funkcií ostali');
SELECT t.ok(t.hr6(:'A10', :'A10', '2026-12-01') = 'null'::jsonb, 'bez údajov z HR je kľúč prázdny');
SELECT t.ok(t.im6(:'A7', :'doc') ->> 'chyba' = 'Nemáte oprávnenie' AND t.im6(:'B1', :'doc') ->> 'chyba' LIKE '%inej organizácii%', 'súbor prijme len správca svojej organizácie');
SET ROLE authenticated; SELECT t.must_fail('SELECT * FROM public.hr_overtime_orders', '%permission denied%'); SELECT t.must_fail('INSERT INTO public.hr_overtime_orders VALUES (gen_random_uuid(), now())', '%permission denied%');
SELECT t.must_fail('SELECT public.hr_import_orders(''{}'', gen_random_uuid(), ''x'')', '%permission denied%'); RESET ROLE;

-- chybný súbor sa odmietne celý
CREATE FUNCTION t.zly6(d jsonb, vzor text) RETURNS boolean LANGUAGE plpgsql AS $$ DECLARE r text; BEGIN r := t.im6('a1000000-0000-4000-8000-000000000001', d) ->> 'chyba';
  IF r IS NULL OR r NOT LIKE vzor OR EXISTS (SELECT 1 FROM public.hr_overtime_orders) OR EXISTS (SELECT 1 FROM public.hr_imports) THEN RAISE NOTICE 'čakalo sa %, prišlo %', vzor, r; RETURN false; END IF; RETURN true; END $$;
SELECT t.ok(t.zly6(jsonb_set(:'doc', '{overtime_orders,days,0,date}', '"2026-11-31"'), '%č. 1 má neplatné%') AND t.zly6(jsonb_set(:'doc', '{overtime_orders,days,1,date}', '"2027-01-01"'), '%č. 2 má neplatné%')
  AND t.zly6(jsonb_set(:'doc', '{overtime_orders,days,0,date}', '5'), '%neplatné%') AND t.zly6(jsonb_set(:'doc', '{overtime_orders,days,0,date}', 'null'), '%neplatné%')
  AND t.zly6(jsonb_set(:'doc', '{overtime_orders,days,0,personnel_number}', '9000010'), '%neplatné%') AND t.zly6(jsonb_set(:'doc', '{overtime_orders,days,0,dovod}', '"x"'), '%neplatné%')
  AND t.zly6(jsonb_set(:'doc', '{overtime_orders,days,0}', '5'), '%neplatné%'), 'zlý deň');
SELECT t.ok(t.zly6(jsonb_set(:'doc', '{overtime_orders,days,3}', :'doc'::jsonb #> '{overtime_orders,days,0}'), '%dvakrát') AND t.zly6(jsonb_set(:'doc', '{counts,overtime_order_days}', '3'), '%nesedia počty%')
  AND t.zly6(:'doc'::jsonb #- '{counts,overtime_order_days}', '%povinné údaje') AND t.zly6(:'doc'::jsonb - 'overtime_orders', '%neznámy údaj') AND t.zly6(jsonb_set(:'doc', '{overtime_orders,to_month}', '"2026-10"'), '%rozsah%')
  AND t.zly6(jsonb_set(:'doc', '{overtime_orders,days}', '{}'), '%rozsah%') AND t.zly6(jsonb_set(:'doc', '{overtime_orders}', 'null'), '%musí byť objekt'), 'zlý celok');

-- náhľad, prijatie, čítanie
SELECT t.im6(:'A1', :'doc', true) AS n1 \gset
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.hr_overtime_orders) AND NOT EXISTS (SELECT 1 FROM public.hr_imports), 'náhľad nič nezapíše');
SELECT t.im6(:'A1', :'doc') AS p1 \gset
SELECT t.ok(:'n1'::jsonb - 'status' = :'p1'::jsonb - 'status' AND :'p1'::jsonb @> '{"status":"imported","client_punches":null,"unknown_count":1,"unknown":["9000098"],"overtime_orders":{"from":"2026-11","to":"2026-12","older":false,"fresh":true,"new":3,"removed":0,"total":4}}'
  AND NOT :'p1'::jsonb -> 'overtime_orders' ? 'unknown', 'prijatie dá presne čísla náhľadu');
SELECT t.ok((SELECT orders_from = '2026-11-01' AND orders_to = '2026-12-31' AND client_from IS NULL FROM public.hr_imports) AND (SELECT count(*) = 1 AND bool_and(details::text !~ '90000') FROM public.audit_log WHERE action = 'hr.imported'), 'záznam o prijatí a audit bez osobných čísel');
SELECT t.hr6(:'A10', :'A10', '2026-12-01') AS h1 \gset
SELECT t.ok(:'h1'::jsonb = '{"absences":[],"closure":null,"punches":[],"overtime_orders":["2026-12-01","2026-12-31"],"orders_at":"2026-12-10T08:00"}'
  AND t.hr6(:'A10', :'A10', '2026-11-01') -> 'overtime_orders' = '["2026-11-30"]', 'zamestnanec vidí dni s príkazom a čas údajov');
SELECT t.ok(t.hr6(:'A10', :'A10', '2027-01-01') = 'null'::jsonb AND t.hr6(:'A7', :'A7', '2026-12-01') = '{"absences":[],"closure":null,"punches":[],"overtime_orders":[],"orders_at":"2026-12-10T08:00"}',
  'mesiac mimo súboru nemá čas údajov; kto príkaz nemá, vidí prázdny zoznam');
SELECT t.ok(t.hr6(:'A7', :'A10', '2026-12-01') = :'h1'::jsonb AND t.hr6(:'A2', :'A10', '2026-12-01') ->> 'chyba' = 'Nemáte oprávnenie' AND public.kiosk_month_settings(:'org_a', :'A10', '2026-12-01') -> 'hr' = :'h1'::jsonb
  AND t.hr6(:'B1', :'B1', '2026-12-01') = 'null'::jsonb, 'vedúci a kiosk vidia to isté, cudzí vedúci a iná organizácia nič');

-- opakovanie, zrušený príkaz, starší súbor, súbor bez časti
SELECT t.ok(t.im6(:'A1', :'doc') -> 'overtime_orders' @> '{"new":0,"removed":0,"older":false,"fresh":false}', 'ten istý súbor znova nič nezmení');
SELECT jsonb_set(jsonb_set(jsonb_set(jsonb_set(:'doc'::jsonb, '{closures_version}', '"2026.12.11.0915"'), '{overtime_orders,from_month}', '"2026-12"'), '{overtime_orders,days}',
  '[{"personnel_number":"9000010","date":"2026-12-02"}]'), '{counts,overtime_order_days}', '1') AS doc2 \gset
SELECT t.ok(t.im6(:'A1', :'doc2') -> 'overtime_orders' @> '{"new":1,"removed":2,"total":1}' AND t.hr6(:'A10', :'A10', '2026-12-01') @> '{"overtime_orders":["2026-12-02"],"orders_at":"2026-12-11T09:15"}'
  AND NOT t.hr6(:'A10', :'A10', '2026-12-01') -> 'overtime_orders' ? '2026-12-01' AND t.hr6(:'A10', :'A10', '2026-11-01') @> '{"overtime_orders":["2026-11-30"],"orders_at":"2026-12-10T08:00"}', 'zrušený príkaz zmizne, iný mesiac ostane');
SELECT t.ok(t.im6(:'A1', :'doc') -> 'overtime_orders' @> '{"older":true,"fresh":false,"new":0,"removed":0}' AND t.hr6(:'A10', :'A10', '2026-12-01') ->> 'orders_at' = '2026-12-11T09:15'
  AND (SELECT count(*) FROM public.hr_overtime_orders) = 2, 'starší súbor sa nepoužije');
SELECT t.ok(t.im6(:'A1', jsonb_set((:'doc2'::jsonb - 'overtime_orders') #- '{counts,overtime_order_days}', '{closures_version}', '"2026.12.12.0800"')) -> 'overtime_orders' = 'null'::jsonb
  AND (SELECT count(*) FROM public.hr_overtime_orders) = 2 AND t.hr6(:'A10', :'A10', '2026-12-01') ->> 'orders_at' = '2026-12-11T09:15', 'súbor bez príkazov (starší HR Access) ich nechá na pokoji');
SELECT t.ok(t.im6(:'A1', jsonb_set(jsonb_set(jsonb_set(:'doc2'::jsonb, '{closures_version}', '"2026.12.13.0800"'), '{client_punches}', '{"from_month":"2026-12","to_month":"2026-12","items":[{"personnel_number":"9000099","at":"2026-12-01T07:00:00","code":"WORK","direction":"IN"},{"personnel_number":"9000010","at":"2026-12-01T07:00:00","code":"WORK","direction":"IN"}]}'),
  '{counts,client_punches}', '2')) @> '{"unknown":["9000099"],"client_punches":{"new":1},"overtime_orders":{"new":0,"removed":0,"fresh":true}}' AND jsonb_array_length(t.hr6(:'A10', :'A10', '2026-12-01') -> 'punches') = 1, 'razenia z klienta a príkazy v jednom súbore');

INSERT INTO public.hr_overtime_orders VALUES (:'B1', '2026-12-05');
SELECT t.ok(t.im6(:'A1', jsonb_set(jsonb_set(jsonb_set(:'doc2'::jsonb, '{closures_version}', '"2026.12.14.0800"'), '{overtime_orders,days}', '[]'), '{counts,overtime_order_days}', '0')) -> 'overtime_orders' @> '{"removed":1,"total":0}'
  AND (SELECT count(*) FROM public.hr_overtime_orders WHERE user_id = :'B1') = 1, 'prázdny zoznam zruší príkazy, iná organizácia ostane');
SELECT t.ok(NOT EXISTS (SELECT * FROM public.punches EXCEPT SELECT * FROM t.raz46) AND (SELECT count(*) FROM public.punches) = (SELECT count(*) FROM t.raz46), 'razenia aplikácie sa nezmenili');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná novú tabuľku');
