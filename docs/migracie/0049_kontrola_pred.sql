-- Kontrola PRED migráciou 0049 (len čítanie). Prvé tri stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0049_kontrola_pred.sql
-- srv1:      docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0049_kontrola_pred.sql
SELECT to_regclass('public.hr_batches') IS NOT NULL AND to_regclass('public.overtime_orders') IS NOT NULL AS mam_0048,
       COALESCE((SELECT position('''restored'', s.restored, ' IN p.prosrc) > 0 FROM pg_proc p WHERE p.oid = to_regprocedure('public.hr_transfer_overview()')), false) AS funkcie_sedia,
       NOT EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) AS ziadny_export,
       to_regclass('public.hr_peer_keys') IS NOT NULL AS uz_je_0049;
