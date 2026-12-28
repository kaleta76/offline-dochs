-- Príprava pred 0037: migrácia nesmie zmeniť žiadnu existujúcu funkciu, spúšťač ani politiku.
CREATE TABLE t.stav37 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f';
CREATE TABLE t.trg37 AS SELECT tgname::text AS n, pg_get_triggerdef(oid) AS d FROM pg_trigger WHERE NOT tgisinternal;
CREATE TABLE t.pol37 AS SELECT md5(string_agg(tablename || policyname || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY tablename, policyname)) AS h FROM pg_policies WHERE schemaname = 'public';
