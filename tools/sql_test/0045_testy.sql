-- Testy migrácie 0045 (tools/sql_test/0045.sh). A1 správca, A7 vedúci zamestnanca A10, A2 cudzí vedúci, B1 správca inej organizácie. Osobné čísla sú vymyslené.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset
UPDATE public.profiles SET sap_id = '9000010' WHERE id = :'A10';
CREATE FUNCTION t.im5(who uuid, d jsonb, dry boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; r := public.import_hr_data(d, dry); RESET ROLE; RETURN r; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;
CREATE FUNCTION t.hr5(who uuid, u uuid, m date) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; r := public.settings_for_month(m, u); RESET ROLE; RETURN r -> 'hr'; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;

-- vzorový súbor: tri razenia A10 (jedno v novembri, zimný čas) a jedno neznáme číslo
SELECT jsonb_build_object('schema_version', 1, 'closures_version', '2026.12.10.0800', 'organization_id', :'org_a', 'closures', '[]'::jsonb,
  'client_punches', jsonb_build_object('from_month', '2026-11', 'to_month', '2026-12', 'items', '[
    {"personnel_number":"9000010","at":"2026-11-30T15:30:00","code":"WORK","direction":"OUT"},
    {"personnel_number":"9000010","at":"2026-12-01T07:00:00","code":"WORK","direction":"IN"},
    {"personnel_number":"9000010","at":"2026-12-01T13:00:05","code":"KURZ_3","direction":"OUT"},
    {"personnel_number":"9000098","at":"2026-12-01T07:00:00","code":"WORK","direction":"IN"}]'::jsonb),
  'counts', '{"closures":0,"counted_punches":0,"client_punches":4}'::jsonb) AS doc \gset

SELECT t.ok((SELECT string_agg(split_part(s.k, '(', 1), ',' ORDER BY s.k) FROM t.stav45 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  = 'hr_month_data,import_hr_data,org_transfer.import_refs,org_transfer.spec', 'zmenili sa len vymenované funkcie');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav45 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'práva doterajších funkcií ostali');
SELECT t.ok(t.hr5(:'A10', :'A10', '2026-12-01') = 'null'::jsonb, 'bez údajov z HR je kľúč prázdny');
SELECT t.ok(t.im5(:'A7', :'doc') ->> 'chyba' = 'Nemáte oprávnenie' AND t.im5(:'B1', :'doc') ->> 'chyba' LIKE '%inej organizácii%', 'súbor prijme len správca svojej organizácie');
SET ROLE authenticated; SELECT t.must_fail('SELECT * FROM public.hr_client_punches', '%permission denied%'); SELECT t.must_fail('SELECT public.hr_import_client(''{}'', gen_random_uuid(), ''x'')', '%permission denied%'); RESET ROLE;

-- chybný súbor sa odmietne celý
CREATE FUNCTION t.zly5(d jsonb, vzor text) RETURNS boolean LANGUAGE plpgsql AS $$ DECLARE r text; BEGIN r := t.im5('a1000000-0000-4000-8000-000000000001', d) ->> 'chyba';
  IF r IS NULL OR r NOT LIKE vzor OR EXISTS (SELECT 1 FROM public.hr_client_punches) OR EXISTS (SELECT 1 FROM public.hr_imports) THEN RAISE NOTICE 'čakalo sa %, prišlo %', vzor, r; RETURN false; END IF; RETURN true; END $$;
SELECT t.ok(t.zly5(jsonb_set(:'doc', '{client_punches,items,0,at}', '"2026-11-31T08:00:00"'), '%č. 1 má neplatné%') AND t.zly5(jsonb_set(:'doc', '{client_punches,items,1,at}', '"2027-01-01T08:00:00"'), '%č. 2 má neplatné%')
  AND t.zly5(jsonb_set(:'doc', '{client_punches,items,0,at}', '"2026-11-30T24:00:00"'), '%neplatné%') AND t.zly5(jsonb_set(:'doc', '{client_punches,items,0,at}', '5'), '%neplatné%')
  AND t.zly5(jsonb_set(:'doc', '{client_punches,items,0,code}', '"work"'), '%neplatné%') AND t.zly5(jsonb_set(:'doc', '{client_punches,items,0,direction}', 'null'), '%neplatné%')
  AND t.zly5(jsonb_set(:'doc', '{client_punches,items,0,personnel_number}', '9000010'), '%neplatné%') AND t.zly5(jsonb_set(:'doc', '{client_punches,items,0,meno}', '"x"'), '%neplatné%')
  AND t.zly5(jsonb_set(:'doc', '{client_punches,items,0}', '5'), '%neplatné%'), 'zlé razenie');
SELECT t.ok(t.zly5(jsonb_set(:'doc', '{client_punches,items,3}', :'doc'::jsonb #> '{client_punches,items,0}'), '%dvakrát') AND t.zly5(jsonb_set(:'doc', '{counts,client_punches}', '3'), '%nesedia počty%')
  AND t.zly5(:'doc'::jsonb #- '{counts,client_punches}', '%povinné údaje') AND t.zly5(:'doc'::jsonb - 'client_punches', '%neznámy údaj') AND t.zly5(jsonb_set(:'doc', '{client_punches,to_month}', '"2026-10"'), '%rozsah%')
  AND t.zly5(jsonb_set(:'doc', '{client_punches,items}', '{}'), '%rozsah%') AND t.zly5(jsonb_set(:'doc', '{client_punches}', 'null'), '%musí byť objekt'), 'zlý celok');

-- náhľad, prijatie, čítanie
SELECT t.im5(:'A1', :'doc', true) AS n1 \gset
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.hr_client_punches) AND NOT EXISTS (SELECT 1 FROM public.hr_imports), 'náhľad nič nezapíše');
SELECT t.im5(:'A1', :'doc') AS p1 \gset
SELECT t.ok(:'n1'::jsonb - 'status' = :'p1'::jsonb - 'status' AND :'p1'::jsonb @> '{"status":"imported","absences":null,"unknown_count":1,"unknown":["9000098"],"client_punches":{"from":"2026-11","to":"2026-12","older":false,"new":3,"removed":0,"total":4}}'
  AND NOT :'p1'::jsonb -> 'client_punches' ? 'unknown', 'prijatie dá presne čísla náhľadu');
SELECT t.ok((SELECT client_from = '2026-11-01' AND client_to = '2026-12-31' AND absences_from IS NULL FROM public.hr_imports) AND (SELECT count(*) = 1 AND bool_and(details::text !~ '90000') FROM public.audit_log WHERE action = 'hr.imported'), 'záznam o prijatí a audit bez osobných čísel');
SELECT t.hr5(:'A10', :'A10', '2026-12-01') AS h1 \gset
SELECT t.ok(:'h1'::jsonb = '{"absences":[],"closure":null,"punches":[{"at":"2026-12-01T06:00:00Z","code":"WORK","direction":"IN"},{"at":"2026-12-01T12:00:05Z","code":"KURZ_3","direction":"OUT"}]}'
  AND jsonb_array_length(t.hr5(:'A10', :'A10', '2026-11-01') -> 'punches') = 1, 'zamestnanec vidí razenia mesiaca, čas je v UTC');
SELECT t.ok(t.hr5(:'A7', :'A10', '2026-12-01') = :'h1'::jsonb AND t.hr5(:'A2', :'A10', '2026-12-01') ->> 'chyba' = 'Nemáte oprávnenie' AND public.kiosk_month_settings(:'org_a', :'A10', '2026-12-01') -> 'hr' = :'h1'::jsonb,
  'vedúci a kiosk vidia to isté, cudzí vedúci nič');

-- opakovanie, novší a starší súbor, súbor bez časti
SELECT t.ok(t.im5(:'A1', :'doc') -> 'client_punches' @> '{"new":0,"removed":0,"older":false}', 'ten istý súbor znova nič nezmení');
SELECT jsonb_set(jsonb_set(jsonb_set(jsonb_set(:'doc'::jsonb, '{closures_version}', '"2026.12.11.0800"'), '{client_punches,from_month}', '"2026-12"'), '{client_punches,items}',
  '[{"personnel_number":"9000010","at":"2026-12-01T07:00:00","code":"WORK","direction":"IN"},{"personnel_number":"9000010","at":"2026-12-01T15:30:00","code":"WORK","direction":"OUT"}]'), '{counts,client_punches}', '2') AS doc2 \gset
SELECT t.ok(t.im5(:'A1', :'doc2') -> 'client_punches' @> '{"new":1,"removed":1,"total":2}' AND jsonb_array_length(t.hr5(:'A10', :'A10', '2026-12-01') -> 'punches') = 2
  AND jsonb_array_length(t.hr5(:'A10', :'A10', '2026-11-01') -> 'punches') = 1, 'novší súbor nahradí len svoje mesiace');
SELECT t.ok(t.im5(:'A1', :'doc') -> 'client_punches' @> '{"older":true,"new":0,"removed":0}', 'starší súbor sa nepoužije');
SELECT t.ok((SELECT client_from IS NULL FROM public.hr_imports ORDER BY imported_at DESC, id LIMIT 1) AND (SELECT count(*) FROM public.hr_client_punches) = 3, 'starší súbor nič nepokazí');
SELECT t.ok(t.im5(:'A1', jsonb_set((:'doc2'::jsonb - 'client_punches') #- '{counts,client_punches}', '{closures_version}', '"2026.12.12.0800"')) -> 'client_punches' = 'null'::jsonb, 'súbor bez časti sa prijme');
SELECT t.ok((SELECT count(*) FROM public.hr_client_punches) = 3, 'súbor bez razení z klienta ich nechá na pokoji');

-- zimný a letný čas, cudzia organizácia, výkon
SELECT t.ok(t.im5(:'A1', jsonb_set(jsonb_set(jsonb_set(jsonb_set(:'doc'::jsonb, '{closures_version}', '"2026.12.13.0800"'), '{client_punches}', '{"from_month":"2026-07","to_month":"2026-07","items":[{"personnel_number":"9000010","at":"2026-07-01T07:00:00","code":"WORK","direction":"IN"}]}'),
  '{counts,client_punches}', '1'), '{closures}', '[]')) ->> 'status' = 'imported' AND t.hr5(:'A10', :'A10', '2026-07-01') #>> '{punches,0,at}' = '2026-07-01T05:00:00Z', 'letný čas');
INSERT INTO public.hr_client_punches VALUES (:'B1', '2026-12-05 08:00', 'WORK', 'IN');
SELECT jsonb_build_object('schema_version', 1, 'closures_version', '2026.12.14.0800', 'organization_id', :'org_a', 'closures', '[]'::jsonb, 'client_punches', jsonb_build_object('from_month', '2026-12', 'to_month', '2026-12', 'items',
  (SELECT jsonb_agg(jsonb_build_object('personnel_number', '9000010', 'at', to_char(timestamp '2026-12-01' + g * interval '40 seconds', 'YYYY-MM-DD"T"HH24:MI:SS'), 'code', 'WORK', 'direction', 'IN')) FROM generate_series(0, 59999) g)),
  'counts', '{"closures":0,"counted_punches":0,"client_punches":60000}'::jsonb) AS velky \gset
SELECT clock_timestamp() AS zac \gset
SELECT t.ok(t.im5(:'A1', :'velky', true) -> 'client_punches' @> '{"total":60000,"older":false}', 'veľký súbor');
SELECT t.ok(clock_timestamp() - :'zac'::timestamptz < interval '30 seconds', 'veľký súbor sa spracuje do 30 sekúnd');
SELECT t.ok((SELECT count(*) FROM public.hr_client_punches WHERE user_id = :'B1') = 1, 'razenia inej organizácie sa nedotknú');

-- do razení aplikácie sa nič nezapísalo a prenos organizácie pozná novú tabuľku
SELECT t.ok(NOT EXISTS (SELECT * FROM public.punches EXCEPT SELECT * FROM t.raz45) AND (SELECT count(*) FROM public.punches) = (SELECT count(*) FROM t.raz45), 'razenia aplikácie sa nezmenili');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná novú tabuľku');
