-- Kontrola PRED migráciou 0037 (len čítanie). Prvé štyri stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0037_kontrola_pred.sql
-- server:    docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0037_kontrola_pred.sql
SELECT to_regclass('public.kiosk_logins') IS NOT NULL AS mam_0027,
       to_regprocedure('public.approval_basis(uuid)') IS NOT NULL AS mam_0032,
       pg_get_functiondef('public.decide_correction(uuid,boolean)'::regprocedure) LIKE '%can_approve_for%'
         AND pg_get_functiondef('public.decide_punch_void(uuid,boolean)'::regprocedure) LIKE '%can_approve_for%' AS rozhodovanie_sedi,
       position('request.jwt.claim.sub' IN pg_get_functiondef('auth.uid()'::regprocedure)) > 0 AS auth_uid_sedi,
       to_regprocedure('public.kiosk_approval_list(text,text,uuid)') IS NOT NULL AS uz_je_0037;
