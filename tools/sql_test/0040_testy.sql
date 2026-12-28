-- Testy migrácie 0040 (tools/sql_test/0040.sh). A1 správca, A7 vedúci zamestnanca A10, A2 cudzí vedúci, B1 správca inej organizácie. Osobné čísla sú vymyslené.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
SELECT m, extract(year FROM m)::int AS y, extract(month FROM m)::int AS mo, to_char(m, 'YYYY-MM') AS ym FROM t.m40 \gset
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
UPDATE public.profiles SET sap_id = '9000010' WHERE id = :'A10';
UPDATE public.profiles SET daily_fund = 7.5;
SELECT coalesce(sap_id, '9000007') AS sap7 FROM public.profiles WHERE id = :'A7' \gset
UPDATE public.profiles SET sap_id = :'sap7' WHERE id = :'A7';
DELETE FROM public.employee_cards WHERE card_fp = t.fp('A10-k');
INSERT INTO public.employee_cards (organization_id, user_id, card_fp, assigned_by) VALUES (:'org_a', :'A10', t.fp('A10-k'), :'A1');

CREATE FUNCTION t.im(who uuid, d jsonb, dry boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; r := public.import_hr_data(d, dry); RESET ROLE; RETURN r; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;
CREATE FUNCTION t.hr(who uuid, u uuid, m date) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; r := public.settings_for_month(m, u); RESET ROLE; RETURN r; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;
CREATE FUNCTION t.n40() RETURNS text LANGUAGE sql VOLATILE AS $$ SELECT (SELECT count(*) FROM public.hr_closures) || '/' || (SELECT count(*) FROM public.hr_absences) || '/' || (SELECT count(*) FROM public.hr_imports) $$;

-- vzorový súbor: A10 má uzavretý mesiac (HR zarátalo prvé dve razenia), neprítomnosti A10 a A7 a jedno neznáme číslo
SELECT jsonb_build_object('schema_version', 1, 'closures_version', '2026.12.01.0800', 'generated_at', '2026-12-01T08:00:00', 'organization_id', :'org_a',
  'closures', jsonb_build_array(jsonb_build_object('personnel_number', '9000010', 'year', :y, 'month', :mo, 'state', 'CLOSED', 'state_seq', 1, 'changed_at', '2026-12-01T07:30:00', 'report_code', 'KOD-1',
    'totals', '{"worked_min":900,"expected_min":900,"balance_min":0}'::jsonb, 'days', '[{"day":2,"worked_min":450,"expected_min":450,"balance_min":0},{"day":3,"worked_min":450,"expected_min":450,"balance_min":0}]'::jsonb,
    'counted_punches', '["C0000000-0000-4000-8000-000000000001","c0000000-0000-4000-8000-000000000002"]'::jsonb)),
  'absences', jsonb_build_object('from_month', :'ym', 'to_month', :'ym', 'days', jsonb_build_array(
    jsonb_build_object('personnel_number', '9000010', 'date', :'ym' || '-04', 'items', '[{"interruption":11,"minutes":450}]'::jsonb),
    jsonb_build_object('personnel_number', :'sap7', 'date', :'ym' || '-05', 'items', '[]'::jsonb),
    jsonb_build_object('personnel_number', '9000098', 'date', :'ym' || '-05', 'items', '[{"interruption":8,"minutes":225}]'::jsonb))),
  'counts', '{"closures":1,"counted_punches":2,"absence_days":3}'::jsonb) AS doc \gset

-- 0. zmenili sa len vymenované funkcie
SELECT t.ok((SELECT string_agg(split_part(s.k, '(', 1), ',' ORDER BY s.k) FROM t.stav40 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  = 'absence_cancel_core,absence_create,absence_overlap,absence_prolong,kiosk_correction_request,kiosk_forgot_request,kiosk_month_settings,kiosk_unverified_act,kiosk_void_request,org_transfer.import_refs,org_transfer.spec,request_punch_void,settings_for_month', 'zmenili sa len vymenované funkcie');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav40 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'práva doterajších funkcií ostali');
SELECT t.ok(t.hr(:'A10', :'A10', :'m') -> 'hr' = 'null'::jsonb, 'bez údajov z HR je kľúč prázdny');

-- 1. práva
SELECT t.ok(t.im(:'A10', :'doc') ->> 'chyba' = 'Nemáte oprávnenie' AND t.im(:'A7', :'doc') ->> 'chyba' = 'Nemáte oprávnenie' AND t.im(:'B1', :'doc') ->> 'chyba' LIKE '%inej organizácii%', 'súbor prijme len správca svojej organizácie');
SET ROLE anon; SELECT t.must_fail('SELECT public.import_hr_data(''{}'')', '%permission denied%'); RESET ROLE;
SET ROLE authenticated; SELECT t.must_fail('SELECT * FROM public.hr_absences', '%permission denied%'); SELECT t.must_fail('SELECT public.hr_month_data(gen_random_uuid(), now()::date)', '%permission denied%'); RESET ROLE;

-- 2. chybný súbor sa odmietne celý
CREATE FUNCTION t.zly(d jsonb, vzor text) RETURNS boolean LANGUAGE plpgsql AS $$ DECLARE r text; BEGIN r := t.im('a1000000-0000-4000-8000-000000000001', d) ->> 'chyba'; IF r IS NULL OR r NOT LIKE vzor OR t.n40() <> '0/0/0' THEN RAISE NOTICE 'čakalo sa %, prišlo % (%)', vzor, r, t.n40(); RETURN false; END IF; RETURN true; END $$;
SELECT t.ok(t.zly('[]', '%musí byť objekt') AND t.zly(:'doc'::jsonb || '{"meno":"x"}', '%neznámy údaj') AND t.zly(:'doc'::jsonb - 'counts', '%povinné údaje') AND t.zly(:'doc'::jsonb || '{"schema_version":2}', '%verzia formátu%')
  AND t.zly(:'doc'::jsonb || '{"closures_version":"2099.01.01.0000"}', '%v budúcnosti%') AND t.zly(:'doc'::jsonb || '{"closures":{}}', '%musí byť zoznam'), 'zlá hlavička');
SELECT t.ok(t.zly(jsonb_set(:'doc', '{closures,0,state_seq}', '2'), '%neplatné údaje') AND t.zly(jsonb_set(:'doc', '{closures,0,month}', '13'), '%neplatné údaje') AND t.zly(jsonb_set(:'doc', '{closures,0,month}', '1.5'), '%neplatné údaje')
  AND t.zly(jsonb_set(:'doc', '{closures,0,changed_at}', '"2026-02-31T00:00:00"'), '%čas zmeny') AND t.zly(jsonb_set(:'doc', '{closures,0,meno}', '"x"'), '%neznámy údaj')
  AND t.zly(jsonb_set(:'doc', '{closures,0,days,0,worked_min}', '449'), '%súčet dní%') AND t.zly(jsonb_set(:'doc', '{closures,0,days,1,day}', '2'), '%neplatný deň') AND t.zly(jsonb_set(:'doc', '{closures,0,totals,worked_min}', '"900"'), '%neplatné súčty')
  AND t.zly(jsonb_set(:'doc', '{closures,0,counted_punches,0}', '"x"'), '%zoznam razení') AND t.zly(jsonb_set(:'doc', '{closures,1}', :'doc'::jsonb #> '{closures,0}'), '%dvakrát') AND t.zly(jsonb_set(:'doc', '{closures,0}', '5'), '%musí byť objekt')
  AND t.zly(jsonb_set(:'doc', '{counts,counted_punches}', '3'), '%nesedia počty%') AND t.zly(jsonb_set(:'doc', '{counts,closures}', '2'), '%nesedia počty%'), 'zlá uzávierka');
SELECT t.ok(t.zly(jsonb_set(:'doc', '{absences,days,0,date}', '"2020-01-01"'), '%neplatné údaje') AND t.zly(jsonb_set(:'doc', '{absences,days,0,date}', to_jsonb(:'ym' || '-45')), '%neplatné údaje') AND t.zly(jsonb_set(:'doc', '{absences,days,0,dovod}', '"x"'), '%neznámy údaj')
  AND t.zly(jsonb_set(:'doc', '{absences,days,0,items,0,interruption}', '1'), '%druh alebo minúty') AND t.zly(jsonb_set(:'doc', '{absences,days,0,items,0,minutes}', '1441'), '%druh alebo minúty')
  AND t.zly(jsonb_set(:'doc', '{absences,days,0,items}', '[{"interruption":8,"minutes":1000},{"interruption":11,"minutes":1000}]'), '%24 hodín') AND t.zly(jsonb_set(:'doc', '{absences,days,1}', :'doc'::jsonb #> '{absences,days,0}'), '%dvakrát')
  AND t.zly(jsonb_set(:'doc', '{absences,to_month}', '"2020-01"'), '%rozsah%') AND t.zly(jsonb_set(:'doc', '{counts,absence_days}', '2'), '%nesedia počty%') AND t.zly(:'doc'::jsonb - 'absences', '%neznámy údaj'), 'zlé neprítomnosti');

-- 3. náhľad nič nezapíše a sedí s prijatím
SELECT t.im(:'A1', :'doc', true) AS n1 \gset
SELECT t.ok(t.n40() = '0/0/0' AND NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'hr.imported') AND :'n1'::jsonb ->> 'status' = 'preview', 'náhľad nič nezapíše');
SELECT t.im(:'A1', :'doc') AS p1 \gset
SELECT t.ok(:'n1'::jsonb - 'status' = :'p1'::jsonb - 'status' AND :'p1'::jsonb ->> 'status' = 'imported' AND t.n40() = '1/2/1', 'prijatie dá presne čísla náhľadu');
SELECT t.ok(:'p1'::jsonb @> '{"closed":1,"reopened":0,"closures_unchanged":0,"outside":1,"unknown_count":1,"unknown":["9000098"],"absences":{"new":2,"changed":0,"removed":0,"total":3,"older":false}}', 'počty: uzávierka, razenie mimo nej, neznáme číslo');
SELECT t.ok((SELECT count(*) = 1 AND bool_and(details::text !~ '90000' AND details ->> 'unknown_count' = '1') FROM public.audit_log WHERE action = 'hr.imported'), 'audit bez osobných čísel');

-- 4. čo vidí mesiac
SELECT t.hr(:'A10', :'A10', :'m') -> 'hr' AS h1 \gset
SELECT t.ok(:'h1'::jsonb #>> '{closure,worked_min}' = '900' AND :'h1'::jsonb #>> '{closure,report_code}' = 'KOD-1' AND jsonb_array_length(:'h1'::jsonb #> '{closure,days}') = 2
  AND :'h1'::jsonb #> '{closure,outside}' = (SELECT jsonb_agg(id) FROM public.punches WHERE client_uuid = 'c0000000-0000-4000-8000-000000000003') AND :'h1'::jsonb #>> '{absences,0,items,0,interruption}' = '11', 'zamestnanec vidí čísla, razenie mimo uzávierky a PN');
SELECT t.ok(t.hr(:'A7', :'A10', :'m') -> 'hr' = :'h1'::jsonb AND t.hr(:'A2', :'A10', :'m') ->> 'chyba' = 'Nemáte oprávnenie' AND public.kiosk_month_settings(:'org_a', :'A10', :'m') -> 'hr' = :'h1'::jsonb, 'vedúci a kiosk vidia to isté, cudzí vedúci nič');
SELECT t.ok(t.hr(:'A7', :'A7', :'m') -> 'hr' -> 'closure' = 'null'::jsonb AND t.hr(:'A7', :'A7', :'m') #> '{hr,absences,0,items}' = '[]'::jsonb, 'HR neprítomnosť neuznalo: prázdny zoznam');

-- 5. razenie sa prijme aj po uzávierke, nové žiadosti nie
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES ('c0000000-0000-4000-8000-000000000004', :'A10', 'WORK', 'OUT', (:'m'::date + 2 + time '16:00') AT TIME ZONE 'Europe/Bratislava', 'correction');
SELECT t.ok(jsonb_array_length(t.hr(:'A10', :'A10', :'m') #> '{hr,closure,outside}') = 2 AND NOT public.is_closed(:'A10', (:'m'::date + 2)::timestamptz), 'razenie po uzávierke v HR sa prijme a je označené');
SELECT id AS pid FROM public.punches WHERE client_uuid = 'c0000000-0000-4000-8000-000000000001' \gset
SELECT set_config('request.jwt.claim.sub', :'A10', false);
SET ROLE authenticated; SELECT t.must_fail(format('SELECT public.request_punch_void(%s, ''skúška'')', :'pid'), 'Mesiac je uzavretý%'); RESET ROLE;
SELECT t.must_fail(format('INSERT INTO public.corrections (user_id, code, direction, at_time, reason) VALUES (%L, ''WORK'', ''IN'', %L, ''skúška'')', :'A10', (:'m'::date + 9 + time '08:00') AT TIME ZONE 'Europe/Bratislava'), 'Mesiac je uzavretý v HR%');
SELECT t.ok(public.kiosk_void_request(repeat('1', 64), t.fp('A10-k'), NULL, :'pid', 'skúška') ->> 'result' = 'closed_month'
  AND public.kiosk_absence(repeat('1', 64), t.fp('A10-k'), NULL, 'request', jsonb_build_object('code', 'SICK', 'from', :'m'::date + 7, 'to', :'m'::date + 13)) ->> 'result' = 'closed_month', 'kiosk: zneplatnenie a PN v mesiaci uzavretom v HR sa odmietnu');
SELECT t.ok(public.absence_overlap(:'org_a', :'A10', :'m'::date + 3, :'m'::date + 3, NULL, NULL, NULL) AND NOT public.absence_overlap(:'org_a', :'A7', :'m'::date + 4, :'m'::date + 4, NULL, NULL, NULL), 'deň s neprítomnosťou z HR sa prekrýva, neuznaný nie');

-- 6. ten istý, starší a novší súbor
SELECT t.ok(t.im(:'A1', :'doc') @> '{"closed":0,"closures_unchanged":1,"absences":{"new":0,"changed":0,"removed":0}}', 'ten istý súbor znova nič nezmení');
SELECT jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(:'doc'::jsonb, '{closures_version}', '"2026.12.02.0800"'), '{closures,0}', jsonb_build_object('personnel_number', '9000010', 'year', :y, 'month', :mo, 'state', 'REOPENED', 'state_seq', 2, 'changed_at', '2026-12-02T07:00:00')),
  '{counts,counted_punches}', '0'), '{absences,days}', jsonb_build_array(jsonb_set(:'doc'::jsonb #> '{absences,days,0}', '{items,0,minutes}', '225'))), '{counts,absence_days}', '1') AS doc2 \gset
SELECT t.ok(t.im(:'A1', :'doc2') @> '{"closed":0,"reopened":1,"absences":{"new":0,"changed":1,"removed":1,"total":1}}' AND t.hr(:'A10', :'A10', :'m') -> 'hr' -> 'closure' = 'null'::jsonb
  AND t.hr(:'A10', :'A10', :'m') #>> '{hr,absences,0,items,0,minutes}' = '225' AND t.hr(:'A7', :'A7', :'m') -> 'hr' = 'null'::jsonb, 'novší súbor: mesiac znova otvorený, neprítomnosti nahradené');
SELECT t.ok(t.im(:'A1', :'doc') @> '{"closed":0,"closures_unchanged":1,"absences":{"older":true,"new":0,"changed":0,"removed":0}}' AND t.hr(:'A10', :'A10', :'m') #>> '{hr,absences,0,items,0,minutes}' = '225', 'starší súbor nič nepokazí');
SELECT t.ok(public.kiosk_void_request(repeat('1', 64), t.fp('A10-k'), NULL, :'pid', 'skúška') ->> 'result' <> 'closed_month', 'po otvorení mesiaca sa dá znova žiadať');
SELECT t.ok(t.im(:'A1', (jsonb_set(jsonb_set(:'doc2'::jsonb, '{closures_version}', '"2026.12.03.0800"'), '{counts}', '{"closures":1,"counted_punches":0}') - 'absences')) -> 'absences' = 'null'::jsonb AND (SELECT count(*) FROM public.hr_absences) = 1, 'súbor bez neprítomností ich nechá na pokoji');

-- 7. dve osoby s rovnakým číslom sa neuhádnu, prenos organizácie, zmazanie účtu
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná nové tabuľky');
SELECT t.ok(public.hr_user(:'org_a', '9000010') = :'A10' AND public.hr_user(:'org_a', '9000098') IS NULL AND public.hr_user((SELECT organization_id FROM public.profiles WHERE id = :'B1'), '9000010') IS DISTINCT FROM :'A10'::uuid, 'účet sa hľadá len vo vlastnej organizácii');
SELECT t.ok(org_transfer.chain_problems_live(ARRAY[:'A10']::uuid[]) = 0, 'hash reťaz drží');
DELETE FROM public.punch_void_requests WHERE status = 'pending';
