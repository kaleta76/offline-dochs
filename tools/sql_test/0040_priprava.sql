-- Príprava pred 0040: odtlačky funkcií, práv, spúšťačov a politík. Mesiac testov = predchádzajúci mesiac. Vymyslené údaje.
CREATE TABLE t.stav40 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
CREATE TABLE t.trg40 AS SELECT tgname::text AS n, pg_get_triggerdef(oid) AS d FROM pg_trigger WHERE NOT tgisinternal;
CREATE TABLE t.m40 AS SELECT (date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava') - interval '1 month')::date AS m;
GRANT SELECT ON t.m40 TO PUBLIC;
DELETE FROM public.punches WHERE user_id = 'aa000000-0000-4000-8000-000000000010';
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source)
SELECT x.u::uuid, 'aa000000-0000-4000-8000-000000000010', 'WORK', x.d, (m + x.dd + x.h::time) AT TIME ZONE 'Europe/Bratislava', 'correction' FROM t.m40, (VALUES
  ('c0000000-0000-4000-8000-000000000001', 'IN', 1, '08:00'), ('c0000000-0000-4000-8000-000000000002', 'OUT', 1, '16:00'),
  ('c0000000-0000-4000-8000-000000000003', 'IN', 2, '08:00')) x(u, d, dd, h);
