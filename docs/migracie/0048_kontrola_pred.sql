-- Kontrola PRED migráciou 0048 (len čítanie). Prvé tri stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0048_kontrola_pred.sql
-- srv1:      docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0048_kontrola_pred.sql
SELECT to_regclass('public.hr_batches') IS NOT NULL AS mam_0047,
       COALESCE((SELECT position('''hr'', public.hr_month_data(_user, m), ' IN p.prosrc) > 0 FROM pg_proc p WHERE p.oid = to_regprocedure('public.settings_for_month(date,uuid)')), false)
         AND COALESCE((SELECT position('''hr'', public.hr_month_data(_uid, m), ' IN p.prosrc) > 0 FROM pg_proc p WHERE p.oid = to_regprocedure('public.kiosk_month_settings(uuid,uuid,date)')), false)
         AND to_regprocedure('public.settings_terminal_save(jsonb,date)') IS NOT NULL AS funkcie_sedia,
       NOT EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) AS ziadny_export,
       to_regclass('public.overtime_orders') IS NOT NULL AS uz_je_0048;
