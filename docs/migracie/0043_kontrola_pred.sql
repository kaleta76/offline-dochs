-- Kontrola PRED migráciou 0043 (len čítanie). Prvé dva stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0043_kontrola_pred.sql
-- server:    docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0043_kontrola_pred.sql
SELECT to_regclass('public.absence_requests') IS NOT NULL AS mam_0039,
       to_regprocedure('public.approval_basis(uuid)') IS NOT NULL AND to_regprocedure('public.approvers_unavailable(uuid)') IS NOT NULL AS mam_0032,
       to_regprocedure('public.my_approval_count()') IS NOT NULL AS uz_je_0043;
