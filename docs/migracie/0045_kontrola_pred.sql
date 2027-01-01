-- Kontrola PRED migráciou 0045 (len čítanie). Prvé tri stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0045_kontrola_pred.sql
-- server:    docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0045_kontrola_pred.sql
SELECT to_regclass('public.hr_imports') IS NOT NULL AS mam_0040,
       COALESCE((SELECT position('a_total, auth.uid()' IN p.prosrc) > 0 FROM pg_proc p WHERE p.oid = to_regprocedure('public.import_hr_data(jsonb,boolean)')), false) AS funkcia_sedi,
       NOT EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) AS ziadny_export,
       to_regclass('public.hr_client_punches') IS NOT NULL AS uz_je_0045;
