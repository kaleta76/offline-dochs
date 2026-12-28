-- Testy migrácie 0039 (tools/sql_test/0039.sh). A7 vedúci (A10, A3), A8 zástupca A7, A2 vedúci (A6), A1 správca, B1 iná organizácia.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
SELECT w, w + 1 AS ut, w + 2 AS st, w + 3 AS stv, w + 4 AS pi, w + 5 AS so, w + 6 AS ne, w + 7 AS w2, w + 11 AS pi2, dnes FROM t.d39 \gset
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
UPDATE public.profiles SET deputy_id = :'A8' WHERE id = :'A7';
UPDATE public.profiles SET daily_fund = 7.5;
DELETE FROM public.corrections WHERE status = 'pending'; DELETE FROM public.punch_void_requests WHERE status = 'pending';
DELETE FROM public.employee_cards WHERE card_fp IN (t.fp('A7-k'), t.fp('A10-k'));
INSERT INTO public.employee_cards (organization_id, user_id, card_fp, assigned_by) VALUES (:'org_a', :'A7', t.fp('A7-k'), :'A1'), (:'org_a', :'A10', t.fp('A10-k'), :'A1');
INSERT INTO public.kiosk_pins (user_id, organization_id, pin_hash) VALUES (:'A7', :'org_a', extensions.crypt('482915', extensions.gen_salt('bf', 4))) ON CONFLICT (user_id) DO UPDATE SET pin_hash = EXCLUDED.pin_hash, fail_n = 0, locked_until = NULL;

-- volania ako prihlásený používateľ a ako kiosk
CREATE FUNCTION t.rq(who uuid, c text, a date, b date, h int DEFAULT NULL, u uuid DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; r := public.absence_request(c, a, b, h, u); RESET ROLE; RETURN r; END $$;
CREATE FUNCTION t.cn(who uuid, i uuid, d date DEFAULT NULL) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; r := public.absence_cancel(i, d); RESET ROLE; RETURN r ->> 'result'; END $$;
CREATE FUNCTION t.ex(who uuid, i uuid, d date) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; r := public.absence_extend(i, d); RESET ROLE; RETURN r ->> 'result'; END $$;
-- op: d = rozhodnutie, c = zrušenie, a = na vedomie; vráti 'ok' alebo text chyby
CREATE FUNCTION t.dc(who uuid, op text, i uuid, ap boolean DEFAULT true) RETURNS text LANGUAGE plpgsql AS $$ BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; IF op = 'd' THEN PERFORM public.decide_absence(i, ap); ELSIF op = 'c' THEN PERFORM public.decide_absence_cancel(i, ap); ELSE PERFORM public.absence_ack(i); END IF; RESET ROLE; RETURN 'ok';
  EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN SQLERRM; END; END $$;
CREATE FUNCTION t.ka(fp text, op text, p jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', '', true); SET LOCAL ROLE anon; r := public.kiosk_absence(repeat('1', 64), fp, NULL, op, p); RESET ROLE; RETURN r; END $$;
-- platné razenia žiadosti ako text „deň kód smer čas“
CREATE FUNCTION t.pn(i uuid) RETURNS text LANGUAGE sql AS $$ SELECT coalesce(string_agg(to_char(client_time AT TIME ZONE 'Europe/Bratislava', 'YYYY-MM-DD ') || code || ' ' || direction || to_char(client_time AT TIME ZONE 'Europe/Bratislava', ' HH24:MI'), ',' ORDER BY client_time), '')
  FROM public.punches WHERE device = 'neprítomnosť ' || i AND voided_at IS NULL $$;
CREATE FUNCTION t.dni(i uuid) RETURNS int LANGUAGE sql AS $$ SELECT count(DISTINCT (client_time AT TIME ZONE 'Europe/Bratislava')::date)::int FROM public.punches WHERE device = 'neprítomnosť ' || i AND voided_at IS NULL $$;

-- stav žiadosti ako text: stav|do|zrušiť od|na vedomie (funkcia, aby po zmene v tom istom príkaze videla nový stav)
CREATE FUNCTION t.sx(i uuid) RETURNS text LANGUAGE sql VOLATILE AS $$ SELECT concat_ws('|', status, date_to, coalesce(cancel_from::text, '-'), CASE WHEN ack_at IS NULL THEN 'n' ELSE 'v' END) FROM public.absence_requests WHERE id = i $$;

-- 0. zmenili sa len vymenované funkcie
SELECT t.ok((SELECT string_agg(split_part(s.k, '(', 1), ',' ORDER BY s.k) FROM t.stav39 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  = 'kiosk_approval_decide,kiosk_approval_info,kiosk_approval_list,org_transfer.import_refs,org_transfer.spec', 'zmenilo sa len päť vymenovaných funkcií');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav39 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')) AND NOT EXISTS (SELECT n, d FROM t.trg39 EXCEPT SELECT tgname::text, pg_get_triggerdef(oid) FROM pg_trigger WHERE NOT tgisinternal), 'práva a spúšťače ostali');

-- 1. ponuka druhov a dni
SELECT t.ok((SELECT string_agg(code || needs_approval, ',') FROM public.absence_types(:'org_a', :'w')) = 'LEAVEtrue,SICKfalse', 'ponuka: len celodenné druhy so žiadosťou a kódom; schvaľovanie podľa HR');
SELECT t.ok((SELECT string_agg(code || needs_approval, ',') FROM public.absence_types((SELECT organization_id FROM public.profiles WHERE id = :'B1'), :'w')) = 'LEAVEtrue,SICKfalse', 'bez Accessu sa dovolenka schvaľuje a PN nie');
SELECT t.ok((SELECT string_agg(day::text || ':' || fund_min, ',' ORDER BY day) FROM public.absence_days(:'org_a', :'A10', :'w', :'ne')) = format('%s:450,%s:450,%s:450,%s:450', :'w', :'ut', :'stv', :'pi'), 'pracovné dni bez sviatku a víkendu');

-- 2. dovolenka: žiadosť, prekrytie, práva, schválenie
SELECT t.rq(:'A10', 'LEAVE', :'w', :'pi2') AS j \gset
SELECT :'j'::jsonb ->> 'id' AS d1 \gset
SELECT t.ok(:'j'::jsonb ->> 'result' = 'ok' AND :'j'::jsonb ->> 'status' = 'pending' AND :'j'::jsonb ->> 'days' = '9' AND t.dni(:'d1') = 0, 'dovolenka čaká, 9 pracovných dní, žiadne razenie');
SELECT t.ok(t.rq(:'A10', 'SICK', :'ut', :'ut') ->> 'result' = 'overlap', 'prekrytie s čakajúcou žiadosťou sa odmietne');
SELECT t.ok(t.rq(:'A10', 'LEAVE', :'so', :'ne') ->> 'result' = 'no_workdays' AND t.rq(:'A10', 'TRIP', :'dnes', :'dnes') ->> 'result' = 'bad_code' AND t.rq(:'A10', 'LEAVE', :'pi', :'w') ->> 'result' = 'bad_request'
  AND t.rq(:'A10', 'LEAVE', :'dnes'::date + 300, :'dnes'::date + 400) ->> 'result' = 'bad_range' AND t.rq(:'A10', 'LEAVE', :'dnes'::date - 70, :'dnes'::date - 69) ->> 'result' = 'too_old', 'víkend, iný druh, obrátený rozsah, priveľmi dopredu a dozadu');
SELECT t.ok(t.dc(:'A10', 'd', :'d1') = 'Nemáte oprávnenie' AND t.dc(:'A2', 'd', :'d1') = 'Nemáte oprávnenie' AND t.dc(:'B1', 'd', :'d1') = 'Nemáte oprávnenie', 'vlastnú, cudzí vedúci ani iná organizácia neschváli');
SELECT t.ok(t.dc(:'A8', 'd', :'d1') = 'ok' AND t.dni(:'d1') = 9 AND t.pn(:'d1') LIKE :'w' || ' LEAVE OUT 08:00,%', 'zástupca schváli: jedno razenie na pracovný deň');
SELECT t.ok(t.dc(:'A7', 'd', :'d1') LIKE 'Žiadosť neexistuje%', 'druhé rozhodnutie sa odmietne');
SELECT t.ok((SELECT bool_and(source = 'correction' AND device_verification = 'confirmed') FROM public.punches WHERE device = 'neprítomnosť ' || :'d1') AND org_transfer.chain_problems_live(ARRAY[:'A10']::uuid[]) = 0, 'razenia sú ako po schválenej oprave a hash reťaz drží');

-- 3. skorší návrat: zamestnanec žiada, vedúci zamietne a potom schváli
SELECT t.ok(t.cn(:'A10', :'d1', :'w2') = 'waiting' AND t.dni(:'d1') = 9 AND t.sx(:'d1') LIKE '%|' || :'w2' || '|n', 'zrušenie schválenej dovolenky čaká na vedúceho');
SELECT t.ok(t.dc(:'A10', 'c', :'d1') = 'Nemáte oprávnenie' AND t.dc(:'A7', 'c', :'d1', false) = 'ok' AND t.dni(:'d1') = 9 AND t.sx(:'d1') LIKE 'approved|%|-|n', 'zamietnuté zrušenie nechá dovolenku v platnosti');
SELECT t.ok(t.cn(:'A10', :'d1', :'w2') = 'waiting' AND t.dc(:'A7', 'c', :'d1') = 'ok' AND t.dni(:'d1') = 4 AND t.sx(:'d1') = 'approved|' || :'ne' || '|-|n', 'schválené skrátenie zneplatní len zvyšné dni');
SELECT t.ok((SELECT count(*) = 5 FROM public.punch_void_requests v JOIN public.punches p ON p.id = v.punch_id AND p.void_request_id = v.id WHERE p.device = 'neprítomnosť ' || :'d1' AND v.status = 'approved' AND v.decided_by = :'A7'), 'zneplatnené dni majú záznam ako schválené zneplatnenie');
SELECT t.ok(t.cn(:'A7', :'d1') = 'ok' AND t.dni(:'d1') = 0 AND t.sx(:'d1') LIKE 'cancelled|%' AND t.cn(:'A10', :'d1') = 'gone', 'vedúci zruší celú bez čakania, druhé zrušenie nejde');
SELECT t.ok(t.rq(:'A10', 'LEAVE', :'w', :'w') ->> 'result' = 'ok', 'po zrušení sa dni dajú zadať znova');
SELECT id AS d2 FROM public.absence_requests WHERE user_id = :'A10' AND status = 'pending' \gset
SELECT t.ok(t.cn(:'A10', :'d2') = 'ok' AND t.sx(:'d2') LIKE 'cancelled|%', 'čakajúcu žiadosť zruší zamestnanec sám');

-- 4. pol dňa
SELECT t.rq(:'A10', 'LEAVE', :'w', :'w', 390) ->> 'id' AS p1 \gset
SELECT t.ok(t.rq(:'A10', 'LEAVE', :'w', :'w') ->> 'result' = 'overlap' AND t.rq(:'A10', 'LEAVE', :'w', :'w', 600) ->> 'result' = 'overlap' AND t.rq(:'A10', 'LEAVE', :'w', :'ut', 390) ->> 'result' = 'bad_request'
  AND t.rq(:'A10', 'LEAVE', :'ut', :'ut', 1300) ->> 'result' = 'bad_request', 'pol dňa: prekrytie, viac dní a presah cez polnoc sa odmietnu');
SELECT t.ok(t.dc(:'A7', 'd', :'p1') = 'ok' AND t.pn(:'p1') = format('%s LEAVE OUT 06:30,%s LEAVE IN 10:15', :'w', :'w'), 'pol dňa je dvojica razení s polovicou fondu');
SELECT t.rq(:'A10', 'LEAVE', :'w', :'w', 615) AS j \gset
SELECT t.ok(:'j'::jsonb ->> 'result' = 'ok', 'druhá polovica dňa sa smie dotýkať');
SELECT t.ok(t.dc(:'A7', 'd', (:'j'::jsonb ->> 'id')::uuid, false) = 'ok' AND t.dni((:'j'::jsonb ->> 'id')::uuid) = 0 AND t.cn(:'A7', :'p1') = 'ok' AND t.pn(:'p1') = '', 'zamietnutie nič nezapíše, zrušenie zneplatní obe razenia');

-- 5. PN: platí hneď, na vedomie, predĺženie, skrátenie, zadanie vedúcim
SELECT t.rq(:'A10', 'SICK', :'w', :'ut') AS j \gset
SELECT :'j'::jsonb ->> 'id' AS s1 \gset
SELECT t.ok(:'j'::jsonb ->> 'status' = 'approved' AND t.dni(:'s1') = 2, 'PN platí hneď');
SELECT t.ok(t.dc(:'A10', 'a', :'s1') = 'Nemáte oprávnenie' AND t.dc(:'A7', 'a', :'s1') = 'ok' AND t.dc(:'A7', 'a', :'s1') LIKE 'Žiadosť neexistuje%', 'na vedomie ju berie vedúci, raz');
SELECT t.ok(t.ex(:'A10', :'s1', :'pi') = 'ok' AND t.dni(:'s1') = 4 AND t.sx(:'s1') LIKE '%|n' AND t.ex(:'A10', :'s1', :'ut') = 'bad_request', 'predĺženie doplní dni a vedúci ju vidí znova');
SELECT t.ok(t.cn(:'A10', :'s1', :'pi') = 'ok' AND t.dni(:'s1') = 3 AND t.ex(:'A10', :'s1', :'pi') = 'ok' AND t.dni(:'s1') = 4, 'skrátenie bez schválenia a opätovné predĺženie na ten istý deň');
SELECT t.rq(:'A7', 'SICK', :'w', :'w', NULL, :'A3') AS j \gset
SELECT t.ok(:'j'::jsonb ->> 'result' = 'ok' AND (SELECT user_id = :'A3' AND created_by = :'A7' FROM public.absence_requests WHERE id = (:'j'::jsonb ->> 'id')::uuid) AND t.rq(:'A7', 'LEAVE', :'ut', :'ut', NULL, :'A3') ->> 'result' = 'bad_code', 'vedúci zadá zamestnancovi PN, dovolenku nie');
SELECT t.must_fail(format('SELECT t.rq(%L, ''SICK'', %L, %L, NULL, %L)', :'A7', :'w', :'w', :'A6'), 'Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.rq(%L, ''SICK'', %L, %L, NULL, %L)', :'A10', :'w', :'w', :'A3'), 'Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.cn(%L, %L)', :'B1', :'s1'), 'Nemáte oprávnenie%');

-- 6. plán z Accessu má prednosť pred kalendárom; staré celodenné razenie sa berie ako prekrytie; uzavretý mesiac
INSERT INTO public.employee_month_plan (organization_id, version_id, personnel_number, month, expected_min)
SELECT :'org_a', public.settings_version_for(:'org_a', :'w'), p.sap_id, m::date, ARRAY(SELECT CASE WHEN g = extract(day FROM :'st'::date) AND m = date_trunc('month', :'st'::date) THEN 360 ELSE 0 END::smallint FROM generate_series(1, 31) g)
  FROM public.profiles p, generate_series(date_trunc('month', :'w'::date), date_trunc('month', :'ne'::date), interval '1 month') m WHERE p.id = :'A6';
SELECT t.ok((SELECT string_agg(day::text || ':' || fund_min, ',') FROM public.absence_days(:'org_a', :'A6', :'w', :'ne')) = :'st' || ':360', 'plán z Accessu určí dni aj fond');
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), :'A3', 'LEAVE', 'OUT', (:'pi'::date + time '08:00') AT TIME ZONE 'Europe/Bratislava', 'correction');
SELECT t.ok(t.rq(:'A3', 'LEAVE', :'stv', :'pi') ->> 'result' = 'overlap' AND t.rq(:'A3', 'LEAVE', :'stv', :'stv') ->> 'result' = 'ok', 'deň s doterajšou celodennou opravou sa nezdvojí');
SELECT id AS c3 FROM public.absence_requests WHERE user_id = :'A3' AND status = 'pending' \gset
INSERT INTO public.month_closures (user_id, year, month, closed_by) VALUES (:'A3', extract(year FROM :'stv'::date)::int, extract(month FROM :'stv'::date)::int, :'A1');
SELECT t.ok(t.dc(:'A7', 'd', :'c3') = 'Mesiac je uzavretý' AND t.sx(:'c3') LIKE 'pending|%' AND t.rq(:'A3', 'SICK', :'stv', :'stv') ->> 'result' = 'overlap' AND t.cn(:'A7', :'c3') = 'ok' AND t.rq(:'A3', 'SICK', :'stv', :'stv') ->> 'result' = 'closed_month', 'do uzavretého mesiaca sa neschváli ani nezadá');
DELETE FROM public.month_closures WHERE user_id = :'A3';

-- 7. čítanie
CREATE FUNCTION t.vidi(who uuid) RETURNS bigint LANGUAGE plpgsql AS $$ DECLARE n bigint; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; SELECT count(*) INTO n FROM public.absence_requests WHERE user_id = 'aa000000-0000-4000-8000-000000000010'; RESET ROLE; RETURN n; END $$;
SELECT t.ok(t.vidi(:'A10') > 0 AND t.vidi(:'A7') > 0 AND t.vidi(:'A8') > 0 AND t.vidi(:'A3') = 0 AND t.vidi(:'A2') = 0 AND t.vidi(:'B1') = 0, 'žiadosti vidí zamestnanec, vedúci a zástupca, nikto iný');
SET ROLE authenticated; SELECT t.must_fail('INSERT INTO public.absence_requests (user_id, code, date_from, date_to, needs_approval, created_by) VALUES (gen_random_uuid(), ''SICK'', now(), now(), false, gen_random_uuid())', '%permission denied%'); RESET ROLE;

-- 8. kiosk: zamestnanec
SELECT t.ka(t.fp('A10-k'), 'info') AS j \gset
SELECT t.ok(jsonb_array_length(:'j'::jsonb -> 'types') = 2 AND EXISTS (SELECT 1 FROM jsonb_array_elements(:'j'::jsonb -> 'items') e WHERE e ->> 'id' = :'s1' AND e ->> 'to' = :'pi') AND t.ka(t.fp('neznama'), 'info') = '{"result":"not_valid"}', 'kiosk: ponuka a vlastné žiadosti, neznáma karta nič');
SELECT t.ok(t.ka(t.fp('A10-k'), 'preview', jsonb_build_object('from', :'w2', 'to', :'pi2')) ->> 'days' = '5' AND t.ka(t.fp('A10-k'), 'preview', jsonb_build_object('from', :'w', 'to', :'w')) ->> 'with_punches' = '1', 'kiosk: náhľad dní a upozornenie na existujúce razenie');
SELECT t.ka(t.fp('A10-k'), 'request', jsonb_build_object('code', 'LEAVE', 'from', :'w2', 'to', :'pi2')) ->> 'id' AS k1 \gset
SELECT t.ok(t.sx(:'k1') LIKE 'pending|%' AND t.ka(t.fp('A10-k'), 'request', '{"code":"LEAVE","from":"xx","to":"2026-01-01"}') ->> 'result' = 'bad_request'
  AND t.ka(t.fp('A7-k'), 'cancel', jsonb_build_object('id', :'k1')) ->> 'result' = 'gone', 'kiosk: žiadosť vznikne, zlý dátum a cudzia žiadosť sa odmietnu');

-- 9. kiosk: schvaľovanie
CREATE FUNCTION t.ap(op text, s uuid DEFAULT NULL, kind text DEFAULT NULL, i uuid DEFAULT NULL, ok boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; f text := t.fp('A7-k'); k text := repeat('1', 64); BEGIN PERFORM set_config('request.jwt.claim.sub', '', true); SET LOCAL ROLE anon;
  r := CASE op WHEN 'info' THEN public.kiosk_approval_info(k, f) WHEN 'login' THEN public.kiosk_approval_login(k, f, '482915') WHEN 'list' THEN public.kiosk_approval_list(k, f, s) ELSE public.kiosk_approval_decide(k, f, s, kind, i, ok) END; RESET ROLE; RETURN r; END $$;
UPDATE public.kiosks SET pin_fail_n = 0, pin_fail_since = NULL;
SELECT t.ap('login') ->> 'session' AS ses \gset
SELECT t.ap('list', :'ses') AS l \gset
SELECT t.ok(t.ap('info') ->> 'pending' = :'l'::jsonb ->> 'total' AND EXISTS (SELECT 1 FROM jsonb_array_elements(:'l'::jsonb -> 'items') e WHERE e ->> 'id' = :'k1' AND e ->> 'kind' = 'absence' AND e ->> 'date_from' = :'w2' AND e ->> 'date_to' = :'pi2')
  AND EXISTS (SELECT 1 FROM jsonb_array_elements(:'l'::jsonb -> 'items') e WHERE e ->> 'id' = :'s1' AND e ->> 'kind' = 'absence_ack'), 'vedúci na kiosku vidí dovolenku na schválenie a PN na vedomie, počet sedí');
SELECT t.ok(t.ap('decide', :'ses', 'absence', :'k1') ->> 'result' = 'ok' AND t.dni(:'k1') = 5 AND t.ap('decide', :'ses', 'absence_ack', :'s1') ->> 'result' = 'ok' AND t.ap('decide', :'ses', 'absence', :'k1') ->> 'result' = 'gone', 'schválenie a vedomie na kiosku');
SELECT t.ok(t.ka(t.fp('A10-k'), 'cancel', jsonb_build_object('id', :'k1', 'from', :'pi2')) ->> 'result' = 'waiting' AND t.ap('decide', :'ses', 'absence_cancel', :'k1') ->> 'result' = 'ok' AND t.dni(:'k1') = 4, 'zrušenie posledného dňa cez kiosk');
SELECT id AS cudz FROM public.absence_requests WHERE false UNION ALL SELECT (t.rq(:'A6', 'SICK', :'st', :'st') ->> 'id')::uuid \gset
SELECT t.ok(t.ap('decide', :'ses', 'absence_ack', :'cudz') ->> 'result' = 'not_allowed', 'cudzí tím na kiosku nerozhodne');

-- 10. export organizácie, neaktívny účet, audit
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná novú tabuľku');
UPDATE public.profiles SET deactivated_at = now() WHERE id = :'A10';
SELECT t.ok(t.ka(t.fp('A10-k'), 'info') ->> 'result' = 'not_valid', 'neaktívny účet na kiosku nič nezadá');
SELECT t.must_fail(format('SELECT t.rq(%L, ''SICK'', %L, %L, NULL, %L)', :'A7', :'dnes', :'dnes', :'A10'), 'Nemáte oprávnenie%');
UPDATE public.profiles SET deactivated_at = NULL WHERE id = :'A10';
SELECT t.ok((SELECT count(DISTINCT action) = 9 FROM public.audit_log WHERE action LIKE 'absence.%'), 'audit: každý druh zmeny má záznam');
SELECT t.ok(org_transfer.chain_problems_live(ARRAY[:'A10', :'A3', :'A6']::uuid[]) = 0, 'hash reťaz drží aj po zneplatneniach');
