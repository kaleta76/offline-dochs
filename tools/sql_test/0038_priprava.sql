-- Príprava pred 0038: odtlačky funkcií, práv, spúšťačov, politík a zoznamov prenosu. Migrácia smie zmeniť len vymenované funkcie.
CREATE TABLE t.stav38 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
CREATE TABLE t.trg38 AS SELECT tgname::text AS n, pg_get_triggerdef(oid) AS d FROM pg_trigger WHERE NOT tgisinternal;
CREATE TABLE t.pol38 AS SELECT md5(string_agg(tablename || policyname || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY tablename, policyname)) AS h FROM pg_policies WHERE schemaname = 'public';
