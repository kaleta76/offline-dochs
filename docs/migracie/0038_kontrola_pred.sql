-- Kontrola PRED migráciou 0038 (len čítanie). Prvé štyri stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0038_kontrola_pred.sql
-- server:    docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0038_kontrola_pred.sql
SELECT to_regclass('public.kiosk_offline_rejects') IS NOT NULL AS mam_0028,
       EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deactivated_at') AS mam_0030,
       position('left(''kiosk: '' || k.label, 74) || '' · PIN''' IN pg_get_functiondef('public.kiosk_login_punch(text,uuid,text,text,uuid)'::regprocedure)) > 0 AS razenie_sedi,
       NOT EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) AS ziadny_export,
       to_regclass('public.kiosk_phone_logins') IS NOT NULL AS uz_je_0038;
