-- Príprava pred migráciou 0031 (kiosk: Môj mesiac a žiadosti): odtlačky stavu, ktorý migrácia nesmie zmeniť, verzie nastavení, plán, razenia a pomocné volania.
-- Spúšťa sa cez tools/sql_test/0031.sh po 0030 a po napodobenine 0022 (0031_nahrada_0022.sql), pred 0031. Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A4 'a4000000-0000-4000-8000-000000000004'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set B2 'b2000000-0000-4000-8000-000000000002'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set KB '3333333333333333333333333333333333333333333333333333333333333333'

-- 1. odtlačky stavu pred migráciou: nič z toho 0031 nesmie zmeniť (pribudnúť majú len päť nových funkcií)
CREATE TABLE t.stav31 (k text PRIMARY KEY, v text);
INSERT INTO t.stav31 SELECT 'def:' || p.oid::regprocedure::text, pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace;
INSERT INTO t.stav31 SELECT 'acl:' || p.oid::regprocedure::text, coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace;
INSERT INTO t.stav31 SELECT 'pol:' || tablename, md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
  FROM pg_policies WHERE schemaname = 'public' GROUP BY tablename;
INSERT INTO t.stav31 SELECT 'cols:' || table_name, string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position)
  FROM information_schema.columns WHERE table_schema = 'public' GROUP BY table_name;
INSERT INTO t.stav31 SELECT 'colgrants:' || table_name, md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name))
  FROM information_schema.column_privileges WHERE table_schema = 'public' GROUP BY table_name;
INSERT INTO t.stav31 SELECT 'trg:' || g.tgname, pg_get_triggerdef(g.oid) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace;
INSERT INTO t.stav31 SELECT 'tables', string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public';
INSERT INTO t.stav31 SELECT 'spec', md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s;
INSERT INTO t.stav31 SELECT 'refs', md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r;
INSERT INTO t.stav31 SELECT 'drift', md5(org_transfer.drift_cols()::text);
SELECT t.ok((SELECT count(*) FROM t.stav31 WHERE k LIKE 'def:%') >= 90 AND (SELECT count(*) FROM t.stav31) >= 250,
            'príprava: odtlačky stavu pred migráciou 0031 sú uložené (' || (SELECT count(*) FROM t.stav31) || ', z toho funkcií ' || (SELECT count(*) FROM t.stav31 WHERE k LIKE 'def:%') || ')');

-- 2. mesiace a verzie nastavení: organizácia A má terminálovú verziu V1 (od 2020) a verziu z Accessu V2 (od predchádzajúceho mesiaca), organizácia B len terminálovú VB
SELECT public.settings_month_now() AS m_cur, (public.settings_month_now() - interval '1 month')::date AS m_prev, (public.settings_month_now() - interval '2 months')::date AS m_old,
       (public.settings_month_now() + interval '1 month')::date AS m_next \gset
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset
INSERT INTO public.settings_versions (id, organization_id, ord, origin, valid_from, reason, config_version, period_from, period_to, config) VALUES
  ('11000000-0000-4000-8000-000000000001', :'org_a', 1, 'terminal', '2020-01-01', 'backfill', NULL, NULL, NULL, '{"rules": {"daily_fund_hours": 7.5}, "holidays": []}'),
  ('11000000-0000-4000-8000-000000000002', :'org_a', 2, 'access',   :'m_prev',    'import',   '2026.12.01.0900', :'m_prev', :'m_cur', '{"rules": {"daily_fund_hours": 7.5}, "holidays": [{"date": "2026-12-24", "name": "Štedrý deň"}]}'),
  ('11000000-0000-4000-8000-0000000000b1', :'org_b', 1, 'terminal', '2020-01-01', 'backfill', NULL, NULL, NULL, '{"rules": {"daily_fund_hours": 8}, "holidays": []}');
INSERT INTO public.organization_settings (organization_id, key, value) VALUES (:'org_a', 'MAX_ODCHYLKA_CASU_MIN', '12')
  ON CONFLICT (organization_id, key) DO UPDATE SET value = '12';
-- plán z Accessu pre A2 (osobné číslo 9000002) vo verzii V2: predchádzajúci a aktuálny mesiac
INSERT INTO public.employee_month_plan (organization_id, version_id, personnel_number, month, employment_pct, fund_id, day_types, expected_min, regime_ids, window_start_min, window_end_min) VALUES
  (:'org_a', '11000000-0000-4000-8000-000000000002', '9000002', :'m_prev', 100, 1, '{PP,PP,VN}', '{450,450,0}', '{0,1,0}', 360, 1020),
  (:'org_a', '11000000-0000-4000-8000-000000000002', '9000002', :'m_cur',  100, 1, '{PP,VN}',    '{450,0}',     NULL,      NULL, NULL);
-- plán v starej (terminálovej) verzii pre A3: v mesiaci patriacom V2 sa nesmie použiť
INSERT INTO public.employee_month_plan (organization_id, version_id, personnel_number, month, employment_pct, fund_id, day_types, expected_min)
VALUES (:'org_a', '11000000-0000-4000-8000-000000000001', '9000003', :'m_prev', 100, 1, '{PP}', '{111}');
SELECT t.ok((SELECT count(*) FROM public.absence_codes WHERE code IN ('WORK', 'DOCTOR')) = 2, 'príprava: kódy WORK a DOCTOR existujú');

-- 3. karty pre A8 (zámok počtu žiadostí o opravu) a A10 (zámok počtu žiadostí o zneplatnenie); oba účty vznikli v 0030_priprava.sql
SELECT t.tap(:'K1', t.fp('A8-karta')) ->> 'claim_code' AS cl_a8 \gset
SELECT t.tap(:'K1', t.fp('A10-karta')) ->> 'claim_code' AS cl_a10 \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_assign(:'cl_a8', :'A8') AS card_a8 \gset
SELECT public.card_assign(:'cl_a10', :'A10') AS card_a10 \gset
RESET ROLE;

-- 4. razenia (client_time sa zadáva priamo; reťaz a čas servera počíta spúšťač)
-- A2: dve razenia v predchádzajúcom mesiaci (5. deň, 08:00 a 12:00 miestneho času)
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time) VALUES
  (gen_random_uuid(), :'A2', 'WORK', 'IN',  (:'m_prev'::date + 4 + time '08:00')::timestamp AT TIME ZONE 'Europe/Bratislava'),
  (gen_random_uuid(), :'A2', 'WORK', 'OUT', (:'m_prev'::date + 4 + time '12:00')::timestamp AT TIME ZONE 'Europe/Bratislava');
SELECT id AS pid_a2 FROM public.punches WHERE user_id = :'A2' ORDER BY client_time LIMIT 1 \gset
-- A3: razenie ešte pred uzávierkou aktuálneho mesiaca
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time) VALUES (gen_random_uuid(), :'A3', 'WORK', 'IN', now() - interval '1 minute');
SELECT id AS pid_a3 FROM public.punches WHERE user_id = :'A3' ORDER BY client_time DESC LIMIT 1 \gset
-- A6: razenia na skúšky zneplatnenia (pred 2, 3, 4 a 20 dňami); A6 je jediný, ktorému sa v teste mení stav (deaktivácia)
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time) VALUES
  (gen_random_uuid(), :'A6', 'WORK', 'IN',  now() - interval '2 days'),
  (gen_random_uuid(), :'A6', 'WORK', 'OUT', now() - interval '3 days'),
  (gen_random_uuid(), :'A6', 'WORK', 'IN',  now() - interval '4 days'),
  (gen_random_uuid(), :'A6', 'WORK', 'IN',  now() - interval '20 days');
SELECT (SELECT id FROM public.punches WHERE user_id = :'A6' AND client_time > now() - interval '2 days 1 hour') AS pid_a6_2d,
       (SELECT id FROM public.punches WHERE user_id = :'A6' AND client_time BETWEEN now() - interval '3 days 1 hour' AND now() - interval '2 days 23 hours') AS pid_a6_3d,
       (SELECT id FROM public.punches WHERE user_id = :'A6' AND client_time BETWEEN now() - interval '4 days 1 hour' AND now() - interval '3 days 23 hours') AS pid_a6_4d,
       (SELECT id FROM public.punches WHERE user_id = :'A6' AND client_time < now() - interval '19 days') AS pid_a6_20d \gset
-- A10: 21 razení; k 20 z nich čaká žiadosť o zneplatnenie (hranica 20 čakajúcich žiadostí)
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time)
SELECT gen_random_uuid(), :'A10', 'WORK', CASE WHEN g % 2 = 0 THEN 'IN' ELSE 'OUT' END, now() - interval '5 days' + g * interval '1 minute' FROM generate_series(1, 21) g;
INSERT INTO public.punch_void_requests (punch_id, user_id, requested_by, reason)
SELECT p.id, p.user_id, p.user_id, 'príprava' FROM (SELECT id, user_id FROM public.punches WHERE user_id = :'A10' ORDER BY client_time LIMIT 20) p;
SELECT id AS pid_a10_free FROM public.punches x WHERE x.user_id = :'A10' AND NOT EXISTS (SELECT 1 FROM public.punch_void_requests r WHERE r.punch_id = x.id) \gset
-- A8: 19 čakajúcich žiadostí o opravu (hranica 20); každá na iný čas pred 5 až 6 dňami
INSERT INTO public.corrections (user_id, code, direction, at_time, reason, status)
SELECT :'A8', 'WORK', 'IN', now() - interval '6 days' + g * interval '1 minute', 'príprava', 'pending' FROM generate_series(1, 19) g;
-- A2: čakajúca žiadosť o zneplatnenie na prvé razenie a čakajúca oprava v predchádzajúcom mesiaci (výpis v Môj mesiac)
INSERT INTO public.punch_void_requests (punch_id, user_id, requested_by, reason) VALUES (:pid_a2, :'A2', :'A2', 'príprava');
INSERT INTO public.corrections (user_id, code, direction, at_time, reason, status)
VALUES (:'A2', 'WORK', 'IN', (:'m_prev'::date + 5 + time '09:30')::timestamp AT TIME ZONE 'Europe/Bratislava', 'príprava', 'pending');
-- B2 (organizácia B, terminálová verzia): jedno razenie v predchádzajúcom mesiaci
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time) VALUES (gen_random_uuid(), :'B2', 'WORK', 'IN', (:'m_prev'::date + 4 + time '07:00')::timestamp AT TIME ZONE 'Europe/Bratislava');

-- 5. uzávierka aktuálneho mesiaca pre A3 (snímka pripína terminálovú verziu V1)
INSERT INTO public.month_closures (user_id, year, month, closed_by) VALUES (:'A3', extract(year FROM :'m_cur'::date)::int, extract(month FROM :'m_cur'::date)::int, :'A1');
INSERT INTO public.month_closure_snapshots (organization_id, user_id, settings_version_id, year, month, daily_fund, punches_count, last_record_hash, result)
VALUES (:'org_a', :'A3', '11000000-0000-4000-8000-000000000001', extract(year FROM :'m_cur'::date)::int, extract(month FROM :'m_cur'::date)::int, 7.5, 1, 'abc', '{"totals": {"work": 0}}');

-- 6. pomocné volania ako kiosk (anon); SET LOCAL ROLE platí do konca príkazu, preto sa výsledok vždy berie cez \gset
CREATE FUNCTION t.km(k text, fp text, lid uuid, m date) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_month(k, fp, lid, m); END $$;
CREATE FUNCTION t.kcr(k text, fp text, lid uuid, items jsonb, reason text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_correction_request(k, fp, lid, items, reason); END $$;
CREATE FUNCTION t.kvr(k text, fp text, lid uuid, pid bigint, reason text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_void_request(k, fp, lid, pid, reason); END $$;
CREATE FUNCTION t.forgot(k text, fp text, lid uuid, code text, dir text, at_t timestamptz) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_forgot_request(k, fp, lid, code, dir, at_t); END $$;
-- Skutočná settings_for_month z 0022 ako prihlásený používateľ (porovnanie so zrkadlom v kiosk_month).
CREATE FUNCTION t.sfm(who uuid, m date, u uuid) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb;
BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; r := public.settings_for_month(m, u); RESET ROLE; RETURN r; END $$;
CREATE FUNCTION t.sw(who uuid, target uuid, act boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', coalesce(who::text, ''), true); SET LOCAL ROLE authenticated; RETURN public.employee_set_active(target, act); END $$;
CREATE FUNCTION t.decide_void(who uuid, rid uuid, ok boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; PERFORM public.decide_punch_void(rid, ok); END $$;
GRANT EXECUTE ON FUNCTION t.km(text, text, uuid, date), t.kcr(text, text, uuid, jsonb, text), t.kvr(text, text, uuid, bigint, text), t.forgot(text, text, uuid, text, text, timestamptz),
  t.sfm(uuid, date, uuid), t.sw(uuid, uuid, boolean), t.decide_void(uuid, uuid, boolean) TO PUBLIC;
SELECT t.reset_kiosks();
-- identifikátory pre testy (každý súbor je samostatné spojenie psql, premenné z \gset sa neprenášajú)
CREATE TABLE t.i31 (k text PRIMARY KEY, v text NOT NULL);
INSERT INTO t.i31 VALUES ('m_cur', :'m_cur'), ('m_prev', :'m_prev'), ('m_old', :'m_old'), ('m_next', :'m_next'), ('org_a', :'org_a'), ('org_b', :'org_b'),
  ('pid_a2', :'pid_a2'), ('pid_a3', :'pid_a3'), ('pid_a6_2d', :'pid_a6_2d'), ('pid_a6_3d', :'pid_a6_3d'), ('pid_a6_4d', :'pid_a6_4d'), ('pid_a6_20d', :'pid_a6_20d'),
  ('pid_a10_free', :'pid_a10_free');
SELECT t.ok((SELECT count(*) = 13 FROM t.i31), 'príprava: razenia a mesiace na skúšky sú založené');
