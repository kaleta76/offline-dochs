-- Kontrola PRED migráciou 0040 (len čítanie). Prvé tri stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0040_kontrola_pred.sql
-- srv1:      docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0040_kontrola_pred.sql
SELECT to_regclass('public.absence_requests') IS NOT NULL AS mam_0039,
       (SELECT count(*) = 8 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('request_punch_void', 'kiosk_correction_request', 'kiosk_void_request',
          'kiosk_forgot_request', 'kiosk_unverified_act', 'absence_create', 'absence_cancel_core', 'absence_prolong') AND position('is_closed(' IN p.prosrc) > 0) AS funkcie_sedia,
       NOT EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) AS ziadny_export,
       to_regclass('public.hr_closures') IS NOT NULL AS uz_je_0040;
