-- Testy migrácie 0052 (tools/sql_test/0052.sh). A1 správca, A7 vedúci zamestnanca A10, A2 cudzí vedúci, B1 správca inej organizácie. Vymyslené údaje.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
UPDATE public.profiles SET sap_id = '9000010', manager_id = :'A7', deactivated_at = NULL WHERE id = :'A10';
CREATE FUNCTION t.c52(who uuid, q text) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; EXECUTE 'SELECT to_jsonb(' || q || ')' INTO r; RESET ROLE; RETURN r; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;
CREATE FUNCTION t.im52(who uuid, d jsonb, dry boolean DEFAULT false) RETURNS jsonb LANGUAGE sql AS $$ SELECT t.c52(who, format('public.import_hr_data(%L, %L)', d, dry)) $$;
CREATE FUNCTION t.hr52(who uuid, u uuid, m date) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN r := t.c52(who, format('public.settings_for_month(%L, %L)', m, u)); RETURN CASE WHEN r ? 'chyba' THEN r ELSE r -> 'hr' END; END $$;

SELECT t.ok((SELECT string_agg(split_part(s.k, '(', 1), ',' ORDER BY s.k) FROM t.stav52 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  = 'approval_setup_summary,hr_batch_accept,hr_month_data,import_hr_data,my_approval_count,org_transfer.import_refs,org_transfer.spec', 'zmenili sa len vymenované funkcie');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav52 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'práva doterajších funkcií ostali');
SET ROLE authenticated; SELECT t.must_fail('SELECT * FROM public.hr_days', '%permission denied%'); SELECT t.must_fail('INSERT INTO public.client_punch_voids DEFAULT VALUES', '%permission denied%');
SELECT t.must_fail('UPDATE public.client_punch_voids SET status = ''approved''', '%permission denied%'); SELECT t.must_fail('SELECT public.hr_import_days(''{}'', gen_random_uuid(), ''x'')', '%permission denied%');
SELECT t.must_fail('SELECT public.client_voids_settle(gen_random_uuid())', '%permission denied%'); RESET ROLE;

-- dve razenia aplikácie: jedno HR zaráta, druhé zruší
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, device, source) VALUES
  ('a0000000-0000-4000-8000-000000005201', :'A10', 'WORK', 'IN', '2026-12-01T06:00:00Z', 'x', 'terminal'), ('a0000000-0000-4000-8000-000000005202', :'A10', 'WORK', 'OUT', '2026-12-01T14:00:00Z', 'x', 'terminal');
SELECT id AS p1 FROM public.punches WHERE client_uuid = 'a0000000-0000-4000-8000-000000005201' \gset
SELECT id AS p2 FROM public.punches WHERE client_uuid = 'a0000000-0000-4000-8000-000000005202' \gset
INSERT INTO t.raz52 SELECT * FROM public.punches WHERE id IN (:p1, :p2);
SELECT jsonb_build_object('schema_version', 1, 'closures_version', '2026.12.10.0800', 'organization_id', :'org_a', 'closures', '[]'::jsonb,
  'client_punches', '{"from_month":"2026-12","to_month":"2026-12","items":[{"personnel_number":"9000010","at":"2026-12-02T07:00:00","code":"WORK","direction":"IN"},
    {"personnel_number":"9000010","at":"2026-12-02T07:00:30","code":"WORK","direction":"IN"},{"personnel_number":"9000010","at":"2026-12-03T07:00:00","code":"WORK","direction":"IN"}]}'::jsonb,
  'hr_days', '{"from_month":"2026-11","to_month":"2026-12","days":[
    {"personnel_number":"9000010","date":"2026-12-01","worked_min":450,"expected_min":450,"balance_min":0,"overtime_min":30,"punches":[
      {"time":"07:00","interruption":1,"phase":"START","origin":"TERMINAL","external_id":"A0000000-0000-4000-8000-000000005201"},{"time":"15:30","interruption":1,"phase":"END","origin":"HR"}],"rejected":["A0000000-0000-4000-8000-000000005202"]},
    {"personnel_number":"9000010","date":"2026-11-30","worked_min":0,"expected_min":450,"balance_min":-450,"overtime_min":0,"punches":[],"rejected":[]},
    {"personnel_number":"9000098","date":"2026-12-01","worked_min":0,"expected_min":0,"balance_min":0,"overtime_min":0,"punches":[],"rejected":[]}]}'::jsonb,
  'counts', '{"closures":0,"counted_punches":0,"client_punches":3,"hr_days":3}'::jsonb) AS doc \gset
SELECT t.ok(t.im52(:'A7', :'doc') ->> 'chyba' = 'Nemáte oprávnenie' AND t.im52(:'B1', :'doc') ->> 'chyba' LIKE '%inej organizácii%', 'súbor prijme len správca svojej organizácie');

-- chybný súbor sa odmietne celý
CREATE FUNCTION t.zly52(d jsonb, vzor text) RETURNS boolean LANGUAGE plpgsql AS $$ DECLARE r text; BEGIN r := t.im52('a1000000-0000-4000-8000-000000000001', d) ->> 'chyba';
  IF r IS NULL OR r NOT LIKE vzor OR EXISTS (SELECT 1 FROM public.hr_days) OR EXISTS (SELECT 1 FROM public.hr_imports) THEN RAISE NOTICE 'čakalo sa %, prišlo %', vzor, r; RETURN false; END IF; RETURN true; END $$;
SELECT t.ok((SELECT bool_and(t.zly52(jsonb_set(:'doc', ('{hr_days,days,0,' || k || '}')::text[], v::jsonb), '%č. 1 má%')) FROM (VALUES ('date', '"2026-11-31"'), ('date', '"2027-01-01"'), ('date', '5'), ('date', 'null'), ('personnel_number', '9000010'), ('personnel_number', '"Jan Novak"'),
  ('worked_min', '-1'), ('worked_min', '"450"'), ('expected_min', '1441'), ('balance_min', '-1441'), ('overtime_min', '1.5'), ('punches', '{}'), ('rejected', '"x"'), ('dovod', '"x"'), ('punches,0,time', '"24:00"'), ('punches,0,time', '"16:00"'),
  ('punches,0,interruption', '0'), ('punches,0,phase', '"IN"'), ('punches,0,origin', '"HR"'), ('punches,1,origin', '"TERMINAL"'), ('punches,1,origin', '"X"'), ('punches,0,external_id', '"x"'), ('punches,0,external_id', 'null'), ('punches,1', '5'),
  ('rejected,0', '"x"'), ('rejected,0', 'null'), ('rejected,0', '"a0000000-0000-4000-8000-000000005201"')) q(k, v)), 'zlý deň');
SELECT t.ok(t.zly52(jsonb_set(:'doc', '{hr_days,days,1,date}', '"2026-12-01"'), '%dvakrát') AND t.zly52(jsonb_set(:'doc', '{counts,hr_days}', '2'), '%nesedia počty%') AND t.zly52(:'doc'::jsonb #- '{counts,hr_days}', '%povinné údaje')
  AND t.zly52(:'doc'::jsonb - 'hr_days', '%neznámy údaj') AND t.zly52(jsonb_set(:'doc', '{hr_days,to_month}', '"2026-10"'), '%rozsah%') AND t.zly52(jsonb_set(:'doc', '{hr_days}', 'null'), '%musí byť objekt')
  AND t.zly52(:'doc'::jsonb #- '{hr_days,days,0,rejected}', '%povinné údaje'), 'zlý celok');

-- náhľad, prijatie, čítanie
SELECT t.im52(:'A1', :'doc', true) AS n1 \gset
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.hr_days) AND NOT EXISTS (SELECT 1 FROM public.hr_imports), 'náhľad nič nezapíše');
SELECT t.im52(:'A1', :'doc') AS r1 \gset
SELECT t.ok(:'n1'::jsonb - 'status' = :'r1'::jsonb - 'status' AND :'r1'::jsonb @> '{"status":"imported","unknown":["9000098"],"hr_days":{"from":"2026-11","to":"2026-12","older":false,"new":2,"changed":0,"removed":0,"total":3}}' AND NOT :'r1'::jsonb -> 'hr_days' ? 'unknown',
  'prijatie dá presne čísla náhľadu');
SELECT t.ok((SELECT days_from = '2026-11-01' AND days_to = '2026-12-31' FROM public.hr_imports), 'rozsah je v zázname o prijatí');
SELECT t.hr52(:'A10', :'A10', '2026-12-01') AS h1 \gset
SELECT t.ok(:'h1'::jsonb -> 'hr_days' = jsonb_build_array(jsonb_build_object('day', '2026-12-01', 'worked_min', 450, 'expected_min', 450, 'balance_min', 0, 'overtime_min', 30, 'rejected', jsonb_build_array(:p2),
  'punches', jsonb_build_array(jsonb_build_object('time', '07:00', 'interruption', 1, 'phase', 'START', 'origin', 'TERMINAL', 'punch_id', :p1), '{"time":"15:30","interruption":1,"phase":"END","origin":"HR","punch_id":null}'::jsonb))), 'zamestnanec vidí deň tak, ako platí v HR');
SELECT t.ok(t.hr52(:'A7', :'A10', '2026-12-01') = :'h1'::jsonb AND t.hr52(:'A2', :'A10', '2026-12-01') ->> 'chyba' = 'Nemáte oprávnenie' AND public.kiosk_month_settings(:'org_a', :'A10', '2026-12-01') -> 'hr' = :'h1'::jsonb
  AND jsonb_array_length(t.hr52(:'A10', :'A10', '2026-11-01') -> 'hr_days') = 1, 'vedúci a kiosk vidia to isté, cudzí vedúci nič');

-- žiadosť o zneplatnenie razenia z klienta
CREATE FUNCTION t.ziad(who uuid, a text, r text DEFAULT 'omyl') RETURNS jsonb LANGUAGE sql AS $$ SELECT t.c52(who, format('public.request_client_punch_void(%L, %L, %L, %L, %L)', 'aa000000-0000-4000-8000-000000000010', a, 'WORK', 'IN', r)) $$;
SELECT t.ok(t.ziad(:'A2', '2026-12-02T06:00:30Z') ->> 'chyba' = 'Nemáte oprávnenie' AND t.ziad(:'B1', '2026-12-02T06:00:30Z') ->> 'chyba' = 'Nemáte oprávnenie' AND t.ziad(:'A10', '2026-12-02T06:00:30Z', ' x ') ->> 'chyba' LIKE 'Dôvod%'
  AND t.ziad(:'A10', '2026-12-02T06:00:31Z') ->> 'chyba' = 'Razenie neexistuje', 'cudzí, bez dôvodu a neznáme razenie nie');
SELECT t.c52(:'A7', 'public.my_approval_count()') AS c0 \gset
SELECT t.ziad(:'A10', '2026-12-02T06:00:30Z') #>> '{}' AS z1 \gset
SELECT t.ok(t.ziad(:'A10', '2026-12-02T06:00:30Z') ->> 'chyba' LIKE '%už žiadosť existuje' AND t.c52(:'A7', 'public.my_approval_count()')::text::int = :'c0'::int + 1 AND (t.c52(:'A1', 'public.approval_setup_summary()') ->> 'pending_voids')::int >= 1,
  'druhá žiadosť nie, vedúcemu pribudla jedna');
SELECT t.ok((SELECT jsonb_agg(x -> 'void') FROM jsonb_array_elements(t.hr52(:'A10', :'A10', '2026-12-01') -> 'punches') x) = '[null,"pending",null]' AND t.c52(:'A1', 'public.client_void_export()') = '[]'::jsonb, 'razenie je označené a do HR ešte nejde');
SELECT t.ok(t.c52(:'A2', format('public.decide_client_punch_void(%L, true)', :'z1')) ->> 'chyba' = 'Nemáte oprávnenie' AND t.c52(:'A2', '(SELECT count(*) FROM public.client_punch_voids)') = '0' AND t.c52(:'B1', '(SELECT count(*) FROM public.client_punch_voids)') = '0'
  AND t.c52(:'A7', '(SELECT count(*) FROM public.client_punch_voids)') = '1' AND t.c52(:'A7', 'public.client_void_export()') ->> 'chyba' = 'Nemáte oprávnenie', 'cudzí nerozhodne ani nevidí, zoznam pre HR má len správca');
UPDATE public.organizations SET strict_approval = true WHERE id = :'org_a';
SELECT t.ok(t.c52(:'A10', format('public.decide_client_punch_void(%L, true)', :'z1')) ->> 'chyba' = 'Nemáte oprávnenie', 'zamestnanec si sám neschváli');
SELECT t.ok(t.c52(:'A7', format('public.decide_client_punch_void(%L, NULL)', :'z1')) ->> 'chyba' = 'Neplatná požiadavka', 'bez rozhodnutia nie');
SELECT t.c52(:'A7', format('public.decide_client_punch_void(%L, true)', :'z1')) \gset x_
SELECT t.ok(t.c52(:'A7', format('public.decide_client_punch_void(%L, true)', :'z1')) ->> 'chyba' LIKE '%vybavená' AND t.c52(:'A1', 'public.client_void_export()') #- '{0,voided_at}' = jsonb_build_array(jsonb_build_object('organization_id', :'org_a', 'personnel_number', '9000010', 'at', '2026-12-02 07:00:30', 'code', 'WORK', 'direction', 'IN'))
  AND t.c52(:'A1', 'public.client_void_export()') #>> '{0,voided_at}' ~ '^[0-9-]{10}T[0-9:]{8}Z$' AND t.c52(:'B1', 'public.client_void_export()') = '[]'::jsonb, 'schválená ide do HR raz a len v svojej organizácii');
SELECT t.ok((SELECT count(*) = 2 AND bool_and(details::text !~ 'omyl|90000') AND bool_or(details ->> 'as' = 'manager') FROM public.audit_log WHERE details ->> 'request_id' = :'z1'), 'audit bez dôvodu a osobného čísla');

-- HR razenie zrušila; čakajúca žiadosť dňa, ktorý HR upravila, je vybavená
SELECT t.ziad(:'A10', '2026-12-03T06:00:00Z') #>> '{}' AS z2 \gset
SELECT jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(:'doc'::jsonb, '{closures_version}', '"2026.12.11.0800"'), '{client_punches,items}', '[{"personnel_number":"9000010","at":"2026-12-02T07:00:00","code":"WORK","direction":"IN"},{"personnel_number":"9000010","at":"2026-12-03T07:00:00","code":"WORK","direction":"IN"}]'),
  '{counts,client_punches}', '2'), '{hr_days}', '{"from_month":"2026-12","to_month":"2026-12","days":[{"personnel_number":"9000010","date":"2026-12-03","worked_min":60,"expected_min":450,"balance_min":-390,"overtime_min":0,"punches":[{"time":"07:00","interruption":1,"phase":"START","origin":"CLIENT"}],"rejected":[]}]}'), '{counts,hr_days}', '1') AS doc2 \gset
SELECT t.ok(t.im52(:'A1', :'doc2', true) -> 'hr_days' @> '{"new":1,"removed":1}' AND (SELECT status = 'pending' FROM public.client_punch_voids WHERE id = :'z2'), 'náhľad žiadosť nevybaví');
SELECT t.ok(t.im52(:'A1', :'doc2') -> 'hr_days' @> '{"new":1,"changed":0,"removed":1}', 'druhý súbor sa prijal');
SELECT t.ok((SELECT string_agg(to_char(day, 'MM-DD'), ',' ORDER BY day) FROM public.hr_days) = '11-30,12-03', 'vrátený pôvodný deň zmizne, iný mesiac ostane');
SELECT t.ok(t.c52(:'A1', 'public.client_void_export()') = '[]'::jsonb AND (SELECT status = 'settled' FROM public.client_punch_voids WHERE id = :'z2') AND (SELECT status = 'approved' FROM public.client_punch_voids WHERE id = :'z1'), 'vybavené sa už neposiela');
SELECT t.ok(t.ziad(:'A10', '2026-12-03T06:00:00Z') ->> 'chyba' LIKE '%upravilo HR%', 'v dni upravenom v HR sa nežiada');
SELECT t.ok(t.im52(:'A1', :'doc') -> 'hr_days' @> '{"older":true,"new":0,"removed":0}' AND (SELECT count(*) FROM public.hr_days) = 2, 'starší súbor sa nepoužije');
SELECT t.ok(t.im52(:'A1', jsonb_set(jsonb_set(:'doc2'::jsonb, '{closures_version}', '"2026.12.12.0800"'), '{hr_days,days,0,worked_min}', '61')) -> 'hr_days' @> '{"new":0,"changed":1,"removed":0}'
  AND t.im52(:'A1', jsonb_set((:'doc2'::jsonb - 'hr_days') #- '{counts,hr_days}', '{closures_version}', '"2026.12.13.0800"')) -> 'hr_days' = 'null'::jsonb AND (SELECT count(*) FROM public.hr_days) = 2, 'zmena dňa; súbor bez upravených dní (starší HR Access) ich nechá');
-- zamietnutie, uzavretý mesiac
SELECT t.ziad(:'A10', '2026-12-02T06:00:00Z') #>> '{}' AS z3 \gset
INSERT INTO public.hr_closures (user_id, year, month, closed, state_seq, changed_at, worked_min, expected_min, balance_min, counted) VALUES (:'A10', 2026, 12, true, 1, now(), 0, 0, 0, '{}');
SELECT t.ok(t.c52(:'A7', format('public.decide_client_punch_void(%L, true)', :'z3')) ->> 'chyba' = 'Mesiac je uzavretý' AND t.c52(:'A7', format('public.decide_client_punch_void(%L, false)', :'z3')) ::text NOT LIKE '%chyba%', 'uzavretý mesiac: dá sa len zamietnuť');
SELECT t.ok((SELECT status = 'rejected' FROM public.client_punch_voids WHERE id = :'z3') AND t.ziad(:'A10', '2026-12-02T06:00:00Z') ->> 'chyba' = 'Mesiac je uzavretý', 'zamietnutá, nová žiadosť v uzavretom mesiaci nie');
SELECT t.ok(NOT EXISTS (SELECT * FROM public.punches EXCEPT SELECT * FROM t.raz52) AND (SELECT count(*) FROM public.punches) = (SELECT count(*) FROM t.raz52), 'razenia aplikácie sa nezmenili');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná nové tabuľky');
