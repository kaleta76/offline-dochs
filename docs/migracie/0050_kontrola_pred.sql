-- Kontrola PRED migráciou 0050 (len čítanie). Prvé tri stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0050_kontrola_pred.sql
-- server:    docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0050_kontrola_pred.sql
SELECT to_regprocedure('public.my_approval_count()') IS NOT NULL AND to_regclass('public.absence_requests') IS NOT NULL AND to_regprocedure('public.kiosk_phone_eligible(uuid,uuid)') IS NOT NULL AS mam_0043,
       COALESCE((SELECT position('me.deactivated_at' IN p.prosrc) > 0 AND position('IF _emp = uid THEN RETURN' IN p.prosrc) > 0 FROM pg_proc p WHERE p.oid = to_regprocedure('public.approval_basis(uuid)')), false) AS mam_0044,
       NOT EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) AS ziadny_export,
       to_regprocedure('public.no_attendance_list()') IS NOT NULL AS uz_je_0050;
