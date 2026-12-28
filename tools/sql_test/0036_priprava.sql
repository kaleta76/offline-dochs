-- Príprava pred 0036: odtlačky funkcií, práv a spúšťačov, ktoré smie migrácia zmeniť len v troch vymenovaných veciach.
CREATE TABLE t.stav36 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f';
CREATE TABLE t.trg36 AS SELECT tgname::text AS n, pg_get_triggerdef(oid) AS d FROM pg_trigger WHERE NOT tgisinternal;
CREATE TABLE t.pol36 AS SELECT md5(string_agg(tablename || policyname || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY tablename, policyname)) AS h FROM pg_policies WHERE schemaname = 'public';
