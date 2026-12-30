-- Testy migrácie 0050 (tools/sql_test/0050.sh). A1 správca, A7 riaditeľ bez dochádzky, A8 jeho zástupca a podriadený, A10 podriadený, B1 iná organizácia. Vymyslené údaje.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava')::date AS m0 \gset
SELECT (:'m0'::date + interval '1 month')::date AS m1, (:'m0'::date + interval '2 months')::date AS m2, (:'m0'::date - interval '1 month')::date AS mm \gset
CREATE FUNCTION t.c50(who uuid, q text) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; EXECUTE 'SELECT to_jsonb(' || q || ')' INTO r; RESET ROLE; RETURN r; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;
CREATE FUNCTION t.k50(q text) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', '', true); SET LOCAL ROLE anon; EXECUTE 'SELECT ' || q INTO r; RESET ROLE; RETURN r; END $$;
CREATE FUNCTION t.zap(who uuid, na boolean, m date) RETURNS jsonb LANGUAGE sql AS $$ SELECT t.c50('a1000000-0000-4000-8000-000000000001', format('public.employee_no_attendance_set(%L, %L, %L)', who, na, m)) $$;

-- 0. nezmenené správanie, kým voľbu nikto nezapne
SELECT t.ok((SELECT string_agg(split_part(s.k, '(', 1), ',' ORDER BY s.k) FROM t.stav50 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  = 'approval_basis,approval_exceptions,approval_setup_summary,kiosk_offline_pin_punch,kiosk_phone_eligible,kiosk_pin_login,kiosk_punch,kiosk_sync,kiosk_tap,my_approval_count'
  AND NOT EXISTS (SELECT 1 FROM t.stav50 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'zmenilo sa presne desať funkcií a žiadne práva');
SELECT t.ok(t.c50(:'A1', 'public.no_attendance_list()') = '[]', 'po migrácii nikto');
SELECT t.ok(t.c50(:'A8', format('public.can_approve_for(%L)', :'A8')) = 'false', 'vlastnú žiadosť zástupca nerozhodne, kým vedúci dochádzku eviduje');

-- 1. oprávnenia a mesiace
SELECT t.ok(t.c50(:'A7', format('public.employee_no_attendance_set(%L, true, %L)', :'A7', :'m0')) ->> 'chyba' = 'Nemáte oprávnenie', 'len správca');
SELECT t.ok(t.c50(:'B1', format('public.employee_no_attendance_set(%L, true, %L)', :'A7', :'m0')) ->> 'chyba' = 'Zamestnanec neexistuje', 'iná organizácia nie');
SET ROLE anon; SELECT t.must_fail('SELECT public.no_attendance_list()', '%permission denied%'); RESET ROLE;
SELECT t.ok(t.zap(:'A7', true, :'mm') ->> 'chyba' LIKE '%len od 1. dňa%' AND t.zap(:'A7', true, :'m0'::date + 1) ->> 'chyba' LIKE '%len od 1. dňa%', 'minulý mesiac ani iný deň nie');
DELETE FROM public.punches WHERE user_id = :'A7';
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), :'A7', 'WORK', 'IN', now() - interval '1 second', 'correction') RETURNING id AS pid \gset
SELECT t.ok(t.zap(:'A7', true, :'m0') ->> 'chyba' LIKE '%Zvoľte neskorší mesiac%', 'mesiac s razením sa odmietne');
UPDATE public.punches SET voided_at = now() WHERE id = :pid;
INSERT INTO public.corrections (user_id, code, direction, at_time, reason) VALUES (:'A7', 'WORK', 'IN', now(), 'skúška') RETURNING id AS cid \gset
SELECT t.ok(t.zap(:'A7', true, :'m0') ->> 'chyba' LIKE '%Zvoľte neskorší mesiac%', 'čakajúca oprava sa odmietne');
DELETE FROM public.corrections WHERE id = :'cid';
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), :'A7', 'WORK', 'IN', :'m0'::timestamp AT TIME ZONE 'Europe/Bratislava' - interval '1 minute', 'correction');
SELECT t.ok(t.zap(:'A7', true, :'m0') @> '{"changed": true, "to": null}', 'zapnutie; staršie razenie nevadí');
SELECT t.ok(t.zap(:'A7', true, :'m0') @> '{"changed": false}' AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'employee.no_attendance_on'), 'opakovanie nič nezmení');

-- 2. zápis odmietne databáza, staršie obdobie ide
SELECT t.must_fail(format('INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), %L, ''WORK'', ''IN'', now(), ''correction'')', :'A7'), 'Tento účet neeviduje%');
SELECT t.must_fail(format('INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), %L, ''WORK'', ''IN'', %L::timestamp AT TIME ZONE ''Europe/Bratislava'', ''correction'')', :'A7', :'m0'), 'Tento účet neeviduje%');
SELECT t.must_fail(format('INSERT INTO public.corrections (user_id, code, direction, at_time, reason) VALUES (%L, ''WORK'', ''IN'', now(), ''skúška'')', :'A7'), 'Tento účet neeviduje%');
SELECT t.must_fail(format('INSERT INTO public.punch_void_requests (punch_id, user_id, requested_by, reason) VALUES (%s, %L, %L, ''skúška'')', :pid, :'A7', :'A7'), 'Tento účet neeviduje%');
SELECT t.must_fail(format('INSERT INTO public.absence_requests (user_id, code, date_from, date_to, needs_approval, status, created_by) VALUES (%L, ''LEAVE'', %L::date - 1, %L, true, ''pending'', %L)', :'A7', :'m0', :'m0', :'A7'), 'Tento účet neeviduje%');
SELECT t.must_fail(format('INSERT INTO public.month_closures (user_id, year, month, closed_by) VALUES (%L, extract(year FROM %L::date)::int, extract(month FROM %L::date)::int, %L)', :'A7', :'m0', :'m0', :'A1'), 'Tento účet neeviduje%');
INSERT INTO public.corrections (user_id, code, direction, at_time, reason) VALUES (:'A7', 'WORK', 'OUT', :'m0'::timestamp AT TIME ZONE 'Europe/Bratislava' - interval '1 second', 'skúška') RETURNING id AS cid \gset
DELETE FROM public.corrections WHERE id = :'cid';

-- 3. kto to vidí
SELECT t.ok(jsonb_array_length(t.c50(:'A7', 'public.no_attendance_list()')) = 1 AND jsonb_array_length(t.c50(:'A1', 'public.no_attendance_list()')) = 1, 'vidí to sám a správca');
SELECT t.ok(t.c50(:'A10', 'public.no_attendance_list()') = '[]' AND t.c50(:'B1', 'public.no_attendance_list()') = '[]', 'podriadený ani iná organizácia nie');

-- 4. kiosk: karta sa pozná, neponúkne razenie, schvaľuje
DELETE FROM public.employee_cards WHERE user_id IN (:'A7', :'A10') OR card_fp IN (t.fp('50-7'), t.fp('50-10'));
INSERT INTO public.employee_cards (organization_id, user_id, card_fp, assigned_by, assigned_at) VALUES (:'org_a', :'A7', t.fp('50-7'), :'A1', now() - interval '3 days'), (:'org_a', :'A10', t.fp('50-10'), :'A1', now() - interval '3 days');
INSERT INTO public.kiosk_pins (user_id, organization_id, pin_hash) VALUES (:'A7', :'org_a', extensions.crypt('482915', extensions.gen_salt('bf', 4)))
  ON CONFLICT (user_id) DO UPDATE SET pin_hash = excluded.pin_hash, fail_n = 0, locked_until = NULL;
UPDATE public.kiosks SET pin_fail_n = 0, pin_fail_since = NULL; UPDATE public.kiosk_org_options SET pin_login = true WHERE organization_id = :'org_a';
SELECT repeat('1', 64) AS key \gset
SELECT t.ok(t.k50(format('public.kiosk_tap(%L, %L)', :'key', t.fp('50-7'))) @> '{"known": true, "attendance": false}' AND t.k50(format('public.kiosk_tap(%L, %L)', :'key', t.fp('50-10'))) @> '{"known": true, "attendance": true}', 'kiosk vie, kto dochádzku neeviduje');
SELECT t.ok((SELECT count(*) FILTER (WHERE c ->> 'fp' = t.fp('50-7')) = 0 AND count(*) FILTER (WHERE c ->> 'fp' = t.fp('50-10')) = 1 FROM jsonb_array_elements(t.k50(format('public.kiosk_sync(%L)', :'key')) -> 'cards') c), 'karta nie je v zozname pre razenie bez siete');
SELECT t.ok(t.k50(format('public.kiosk_punch(%L, %L, ''WORK'', ''IN'', gen_random_uuid(), now())', :'key', t.fp('50-7'))) ->> 'result' = 'card_not_valid', 'razenie kartou sa odmietne ako výsledok, nie výnimkou');
SELECT t.ok(t.k50(format('public.kiosk_pin_login(%L, ''9000007'', ''482915'')', :'key')) ->> 'result' = 'bad_login', 'prihlásenie PIN-om na razenie nejde');
UPDATE public.kiosks SET pin_fail_n = 0, pin_fail_since = NULL;
SELECT public.kiosk_offline_pin_punch(:'key', '9000007', '482915', 'WORK', 'IN', gen_random_uuid(), now());
SELECT t.ok((SELECT reason = 'not_allowed' FROM public.kiosk_offline_rejects WHERE user_id = :'A7' ORDER BY created_at DESC LIMIT 1) AND NOT public.kiosk_phone_eligible(:'org_a', :'A7'), 'PIN bez siete ani mobil nerazí');
INSERT INTO public.corrections (user_id, code, direction, at_time, reason) VALUES (:'A10', 'WORK', 'IN', now() - interval '3 days', 'skúška') RETURNING id AS c10 \gset
SELECT t.k50(format('public.kiosk_approval_login(%L, %L, ''482915'')', :'key', t.fp('50-7'))) ->> 'session' AS s7 \gset
SELECT t.ok(t.k50(format('public.kiosk_approval_decide(%L, %L, %L, ''correction'', %L, true)', :'key', t.fp('50-7'), :'s7', :'c10')) ->> 'result' = 'ok', 'na kiosku schvaľuje ďalej');

-- 5. zástupca a vlastná žiadosť
INSERT INTO public.corrections (user_id, code, direction, at_time, reason) VALUES (:'A8', 'WORK', 'IN', now() - interval '2 days', 'skúška') RETURNING id AS c8 \gset
SELECT t.ok(t.c50(:'A8', 'public.my_approval_count()') = '1', 'vlastná žiadosť sa zástupcovi započíta');
SELECT t.ok(t.c50(:'A10', format('public.can_approve_for(%L)', :'A10')) = 'false', 'iný podriadený vlastnú žiadosť nerozhodne');
UPDATE public.organizations SET strict_approval = false;
SELECT t.ok(t.c50(:'A8', format('public.can_approve_for(%L)', :'A8')) = 'false', 'bez prísneho schvaľovania sa nič nemení');
UPDATE public.organizations SET strict_approval = true;
SELECT t.c50(:'A8', format('public.decide_correction(%L, true)::text', :'c8')) AS r \gset
SELECT t.ok((SELECT status = 'approved' FROM public.corrections WHERE id = :'c8'), 'zástupca vlastnú žiadosť schváli');
INSERT INTO public.absence_requests (user_id, code, date_from, date_to, needs_approval, status, created_by) VALUES (:'A8', 'LEAVE', current_date + 40, current_date + 40, true, 'pending', :'A8') RETURNING id AS ab \gset
SELECT t.c50(:'A8', format('public.decide_absence(%L, false)::text', :'ab')) AS r \gset
CREATE FUNCTION t.vyn() RETURNS text LANGUAGE plpgsql AS $$ DECLARE r text; BEGIN PERFORM set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-000000000001', true); SET LOCAL ROLE authenticated;
  SELECT string_agg(e.kind, ',' ORDER BY e.kind) INTO r FROM public.approval_exceptions() e WHERE e.basis = 'self'; RESET ROLE; RETURN r; END $$;
SELECT t.ok(t.vyn() = 'absence.rejected,correction_approved', 'správca vidí, čo zástupca rozhodol sám sebe');
SELECT t.c50(:'A1', 'public.approval_setup_summary()') ->> 'without_manager' AS w1 \gset
SELECT t.ok(:w1 = (SELECT count(*) - 1 FROM public.profiles WHERE organization_id = :'org_a' AND deactivated_at IS NULL AND manager_id IS NULL), 'riaditeľ nie je medzi zamestnancami bez vedúceho');

-- 6. vypnutie, nadviazanie, budúci mesiac
SELECT t.ok(t.zap(:'A7', false, :'m2') @> jsonb_build_object('changed', true, 'from', :'m0', 'to', :'m2') AND t.zap(:'A7', false, :'m2') @> '{"changed": false}', 'vypnutie od budúceho mesiaca');
SELECT t.ok(public.no_attendance_days(:'A7', :'m1', :'m1') AND NOT public.no_attendance_days(:'A7', :'m2', :'m2'), 'koniec platí od 1. dňa mesiaca');
SELECT t.ok(t.zap(:'A7', true, :'m2') @> jsonb_build_object('from', :'m0', 'to', NULL), 'nadväzujúce zapnutie obdobie spojí');
SELECT t.ok(t.zap(:'A7', false, :'m0') @> '{"changed": true, "from": null, "to": null}', 'vypnutie od začiatku voľbu zruší');
SELECT t.ok(t.c50(:'A8', format('public.can_approve_for(%L)', :'A8')) = 'false', 'po vypnutí zástupca vlastnú žiadosť nerozhodne');
SELECT t.ok(t.zap(:'A7', true, :'m1') @> '{"changed": true}' AND t.k50(format('public.kiosk_tap(%L, %L)', :'key', t.fp('50-7'))) @> '{"attendance": true}', 'zapnuté od budúceho mesiaca: dnes ešte razí');
SELECT t.must_fail(format('UPDATE public.profiles SET no_attendance_from = %L::date + 3 WHERE id = %L', :'m0', :'A7'), '%profiles_no_attendance_months%');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná všetko');
