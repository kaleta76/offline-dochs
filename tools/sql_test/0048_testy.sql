-- Testy migrácie 0048 (tools/sql_test/0048.sh). A1 správca, A7 vedúci zamestnanca A10, A2 cudzí vedúci, B1 správca inej organizácie. Vymyslené údaje.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT m0, m1, p1, to_char(m0, 'YYYY-MM') AS y0 FROM t.m48 \gset
CREATE FUNCTION t.c48(who uuid, q text) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; EXECUTE 'SELECT to_jsonb(' || q || ')' INTO r; RESET ROLE; RETURN r; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;
CREATE FUNCTION t.novy(who uuid, u uuid, a date, b date, n text DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$ SELECT t.c48(who, format('public.overtime_order_create(%L, %L, %L, %L)', u, a, b, n)) $$;
CREATE FUNCTION t.dni(who uuid, u uuid, m date) RETURNS jsonb LANGUAGE sql AS $$ SELECT t.c48(who, format('public.settings_for_month(%L, %L)', m, u)) -> 'app_orders' $$;
CREATE FUNCTION t.zrus(id jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT t.c48('a1000000-0000-4000-8000-000000000001', format('public.overtime_order_cancel(%L)', id #>> '{}')) $$;

SELECT t.ok((SELECT string_agg(split_part(s.k, '(', 1), ',' ORDER BY s.k) FROM t.stav48 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  = 'kiosk_month_settings,org_transfer.import_refs,org_transfer.spec,settings_for_month' AND NOT EXISTS (SELECT 1 FROM t.stav48 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'zmenili sa len vymenované funkcie, práva ostali');
SET ROLE authenticated; SELECT t.must_fail('SELECT * FROM public.overtime_orders', '%permission denied%'); SELECT t.must_fail('SELECT public.app_overtime_days(gen_random_uuid(), now()::date)', '%permission denied%'); RESET ROLE;
SELECT t.ok((SELECT bool_and(t.c48(:'A7', q) ->> 'chyba' = 'Nemáte oprávnenie') FROM unnest(ARRAY['public.overtime_orders_list(now()::date)', 'public.overtime_order_cancel(gen_random_uuid())', 'public.overtime_button_add()',
  'public.overtime_order_create(gen_random_uuid(), now()::date, now()::date)']) q), 'zadáva a ruší len správca');
SELECT t.ok(t.dni(:'A10', :'A10', :'m0') = '[]'::jsonb AND t.dni(:'A10', :'A10', :'m1') = 'null'::jsonb, 'mesiac aplikácie má prázdny zoznam, o mesiaci HR aplikácia nerozhoduje');

-- zadanie
SELECT t.ok(t.novy(:'A1', :'A10', :'m1', :'m1') ->> 'chyba' LIKE '%rozhoduje HR%' AND t.novy(:'A1', :'A10', (:'m0'::date - 1), :'m0') ->> 'chyba' LIKE '%rozhoduje HR%' AND t.novy(:'A1', :'A10', :'p1', :'m0') ->> 'chyba' LIKE '%platné obdobie%'
  AND t.novy(:'A1', :'A10', :'m0', :'m0'::date + 400) ->> 'chyba' LIKE '%platné obdobie%' AND t.novy(:'A1', :'A10', :'m0'::date + 400, :'m0'::date + 401) ->> 'chyba' LIKE '%rok dopredu%'
  AND t.novy(:'A1', :'B1', :'m0', :'m0') ->> 'chyba' LIKE '%neexistuje%' AND t.novy(:'A1', :'A10', :'m0', :'m0', repeat('x', 41)) ->> 'chyba' LIKE '%40 znakov%' AND t.novy(:'A1', :'A10', NULL, :'m0') ->> 'chyba' LIKE '%platné%', 'neplatný príkaz');
SELECT t.novy(:'A1', :'A10', :'p1'::date - 2, :'p1'::date + 1, '  12/2026 ') AS o1 \gset
SELECT t.ok(t.dni(:'A10', :'A10', :'m0') = jsonb_build_array((:'p1'::date - 2)::text, (:'p1'::date - 1)::text) AND t.dni(:'A7', :'A10', :'p1') = jsonb_build_array(:'p1', (:'p1'::date + 1)::text)
  AND public.kiosk_month_settings(:'org_a', :'A10', :'m0') -> 'app_orders' = t.dni(:'A10', :'A10', :'m0') AND t.dni(:'A7', :'A7', :'m0') = '[]'::jsonb, 'príkaz cez koniec mesiaca vidí zamestnanec, vedúci aj kiosk v oboch mesiacoch');
SELECT t.ok(t.c48(:'A2', format('public.settings_for_month(%L, %L)', :'m0', :'A10')) ->> 'chyba' = 'Nemáte oprávnenie', 'cudzí vedúci nič');
SELECT t.ok(t.novy(:'A1', :'A10', :'p1', :'p1') ->> 'chyba' LIKE '%už má%' AND NOT t.novy(:'A1', :'A7', :'p1', :'p1') ? 'chyba', 'dva príkazy na ten istý deň nie');
SELECT t.c48(:'A1', format('public.overtime_orders_list(%L)', :'m0')) AS l1 \gset
SELECT t.ok(:'l1'::jsonb @> '{"allowed":true,"button":false}' AND jsonb_array_length(:'l1'::jsonb -> 'orders') = 1 AND :'l1'::jsonb #>> '{orders,0,number}' = '12/2026' AND t.c48(:'A1', format('public.overtime_orders_list(%L)', :'m1')) @> '{"allowed":false,"orders":[]}'
  AND t.c48(:'B1', format('public.overtime_orders_list(%L)', :'m0')) -> 'orders' = '[]'::jsonb, 'zoznam mesiaca pre správcu');

-- HR pošle vlastný zoznam: platí HR
INSERT INTO public.hr_imports (organization_id, closures_version, orders_from, orders_to, closures, absence_days) VALUES (:'org_a', '2026.01.01.0800', :'m0', (:'p1'::date - 1), 0, 0);
SELECT t.ok(t.dni(:'A10', :'A10', :'m0') = 'null'::jsonb AND t.dni(:'A10', :'A10', :'p1') <> 'null'::jsonb AND t.novy(:'A1', :'A10', :'m0', :'m0') ->> 'chyba' LIKE '%rozhoduje HR%', 'keď príkazy pošle HR, platia len tie');
DELETE FROM public.hr_imports WHERE closures_version = '2026.01.01.0800';

-- zrušenie a uzavretý mesiac
INSERT INTO public.month_closures (user_id, year, month, closed_by) SELECT :'A10', extract(year FROM :'m0'::date)::int, extract(month FROM :'m0'::date)::int, :'A1';
SELECT t.ok(t.novy(:'A1', :'A10', :'m0', :'m0') ->> 'chyba' LIKE '%je uzavretý%', 'do uzavretého mesiaca sa nezadá');
SELECT t.ok(t.zrus(:'o1') = '"shortened"' AND t.dni(:'A10', :'A10', :'p1') = '[]'::jsonb AND jsonb_array_length(t.dni(:'A10', :'A10', :'m0')) = 2 AND t.zrus(:'o1') ->> 'chyba' LIKE '%uzavretý%', 'zrušenie nechá dni uzavretého mesiaca');
DELETE FROM public.month_closures WHERE user_id = :'A10';
SELECT t.ok(t.zrus(:'o1') = '"cancelled"' AND t.zrus(:'o1') = '"cancelled"' AND t.dni(:'A10', :'A10', :'m0') = '[]'::jsonb AND NOT t.novy(:'A1', :'A10', :'p1'::date - 2, :'p1'::date - 2) ? 'chyba', 'zrušený neplatí a dá sa zadať nový');
SELECT t.ok((SELECT count(*) = 1 AND bool_and(cancelled_by = :'A1') FROM public.overtime_orders WHERE cancelled_at IS NOT NULL) AND t.c48(:'B1', format('public.overtime_order_cancel(%L)', :'o1'::jsonb #>> '{}')) ->> 'chyba' LIKE '%neexistuje%', 'záznam ostáva, cudzia organizácia nezruší');
SELECT t.ok((SELECT count(*) >= 5 AND bool_and(details::text NOT LIKE '%12/2026%') FROM public.audit_log WHERE action LIKE 'overtime.order%'), 'audit bez čísla príkazu');

-- tlačidlo
SELECT t.ok(t.c48(:'A1', format('public.overtime_button_add(%L)', :'m1')) ->> 'chyba' LIKE '%patrí HR%', 'v mesiaci HR sa tlačidlo nepridá');
SELECT t.c48(:'A1', format('public.overtime_button_add(%L)', :'m0')); SELECT t.c48(:'A1', format('public.overtime_button_add(%L)', :'m0'));
SELECT t.ok((SELECT count(*) FROM public.settings_versions WHERE organization_id = :'org_a') = 4 AND (SELECT config -> 'terminal_code_map' @> '[{"code":"PRER3","interruption":3}]' AND config -> 'interruptions' @> '[{"code":3,"terminal_label":"Nadčas","terminal_order":5,"calc":"COUNTED"}]'
    AND jsonb_array_length(config -> 'interruptions') = 3 FROM public.settings_versions WHERE organization_id = :'org_a' ORDER BY ord DESC LIMIT 1)
  AND EXISTS (SELECT 1 FROM public.organization_codes WHERE organization_id = :'org_a' AND code = 'PRER3' AND name = 'Nadčas') AND t.c48(:'A1', format('public.overtime_orders_list(%L)', :'m0')) @> '{"button":true}', 'tlačidlo pribudne raz, aj s kódom v číselníku');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná novú tabuľku');
