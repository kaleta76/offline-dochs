-- Príprava pred 0045: odtlačky funkcií a práv. Vymyslené údaje.
CREATE TABLE t.stav45 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
CREATE TABLE t.raz45 AS SELECT * FROM public.punches;
