-- Kontrola PRED migráciou 0039 (len čítanie). Prvé štyri stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0039_kontrola_pred.sql
-- srv1:      docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0039_kontrola_pred.sql
SELECT to_regprocedure('public.kiosk_month_plan(uuid,uuid,date)') IS NOT NULL AS mam_0031,
       to_regprocedure('public.can_approve_for(uuid)') IS NOT NULL AND to_regprocedure('public.kiosk_approval_list(text,text,uuid)') IS NOT NULL AS mam_0032_a_0037,
       NOT EXISTS (SELECT 1 FROM public.organizations o WHERE public.settings_version_for(o.id, public.settings_month_now()) IS NULL) AS nastavenia_su,
       NOT EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) AS ziadny_export,
       to_regclass('public.absence_requests') IS NOT NULL AS uz_je_0039;
