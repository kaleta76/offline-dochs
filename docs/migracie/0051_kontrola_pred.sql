-- Kontrola PRED migráciou 0051 (len čítanie). Prvý stĺpec má byť t, druhý f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0051_kontrola_pred.sql
-- srv1:      docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0051_kontrola_pred.sql
SELECT to_regprocedure('public.my_organization()') IS NOT NULL AND to_regclass('public.audit_log') IS NOT NULL AS zaklad_je, to_regnamespace('dochs_server') IS NOT NULL AS uz_je_0051;
