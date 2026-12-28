-- Príprava pred 0039: odtlačky funkcií, práv, spúšťačov a politík; nastavenia z Accessu (dovolenka so schvaľovaním, PN bez), sviatok a karty. Vymyslené údaje.
CREATE TABLE t.stav39 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
CREATE TABLE t.trg39 AS SELECT tgname::text AS n, pg_get_triggerdef(oid) AS d FROM pg_trigger WHERE NOT tgisinternal;
CREATE TABLE t.pol39 AS SELECT md5(string_agg(tablename || policyname || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY tablename, policyname)) AS h FROM pg_policies WHERE schemaname = 'public';
-- w = pondelok o dva týždne; streda toho týždňa je sviatok
CREATE TABLE t.d39 AS SELECT (date_trunc('week', now() AT TIME ZONE 'Europe/Bratislava') + interval '14 days')::date AS w, (now() AT TIME ZONE 'Europe/Bratislava')::date AS dnes;
GRANT SELECT ON t.d39 TO PUBLIC;
INSERT INTO public.settings_versions (organization_id, ord, origin, valid_from, reason, config_version, config)
SELECT o.id, 1, 'access', '2020-01-01', 'import', '2026.12.01.0900', jsonb_build_object(
  'rules', jsonb_build_object('correction_deadline_day', 0), 'holidays', jsonb_build_array(jsonb_build_object('date', to_char((SELECT w + 2 FROM t.d39), 'YYYY-MM-DD'), 'name', 'Skúšobný sviatok')),
  'interruptions', '[{"code":1,"name":"Práca"},{"code":2,"name":"Lekár","terminal_button":true},{"code":8,"name":"Dovolenka","full_day_only":true,"terminal_request":true,"needs_approval":true},
                     {"code":11,"name":"Nemoc","full_day_only":true,"terminal_request":true},{"code":12,"name":"Cesta","terminal_request":true},{"code":13,"name":"Bez kódu","full_day_only":true,"terminal_request":true}]'::jsonb,
  'terminal_code_map', '[{"code":"WORK","interruption":1},{"code":"DOCTOR","interruption":2},{"code":"LEAVE","interruption":8},{"code":"SICK","interruption":11},{"code":"TRIP","interruption":12}]'::jsonb)
  FROM public.organizations o WHERE o.id = (SELECT organization_id FROM public.profiles WHERE id = 'a1000000-0000-4000-8000-000000000001');
INSERT INTO public.settings_versions (organization_id, ord, origin, valid_from, reason, config)
SELECT o.id, 1, 'terminal', '2020-01-01', 'backfill', '{"interruptions":[{"code":8,"name":"Dovolenka","full_day_only":true,"terminal_request":true},{"code":11,"name":"PN","full_day_only":true,"terminal_request":true}],
  "terminal_code_map":[{"code":"LEAVE","interruption":8},{"code":"SICK","interruption":11}]}'::jsonb
  FROM public.organizations o WHERE NOT EXISTS (SELECT 1 FROM public.settings_versions v WHERE v.organization_id = o.id);
