-- Kontrola PRED migráciou 0044 (len čítanie). Prvé štyri stĺpce majú byť t, posledný f (0044 ešte nebežala).
-- Ak je id_sedi f, v databáze je razenie s číslom mimo poradia (nález A1). Migráciu možno spustiť, ale napíšte Claudovi: také razenie treba riešiť zvlášť.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0044_kontrola_pred.sql
-- srv1:      docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0044_kontrola_pred.sql
SELECT to_regprocedure('public.punches_app_guard()') IS NOT NULL AS mam_0036,
       to_regprocedure('public.approval_basis(uuid)') IS NOT NULL AND to_regprocedure('public.punches_active_guard()') IS NOT NULL AS mam_0030_a_0032,
       (SELECT count(*) = 1 FROM regexp_matches(pg_get_functiondef('public.kiosk_punch(text,text,text,text,uuid,timestamptz)'::regprocedure), 'SELECT x\.id, x\.kiosk_id INTO ex', 'g')) AS kiosk_punch_sedi,
       COALESCE((SELECT min(p.id) > 0 AND max(p.id) <= (SELECT s.last_value FROM public.punches_id_seq s) FROM public.punches p), true) AS id_sedi,
       NOT has_table_privilege('authenticated', 'public.punches', 'INSERT') AS uz_je_0044;
