-- Kontrola PRED migráciou 0047 (len čítanie). Prvé tri stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0047_kontrola_pred.sql
-- server:    docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0047_kontrola_pred.sql
SELECT to_regclass('public.hr_overtime_orders') IS NOT NULL AS mam_0046,
       to_regprocedure('public.settings_import_access(jsonb,boolean,date,boolean)') IS NOT NULL AS funkcie_sedia,
       NOT EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) AS ziadny_export,
       to_regclass('public.hr_batches') IS NOT NULL AS uz_je_0047;
