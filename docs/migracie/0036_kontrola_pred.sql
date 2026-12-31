-- Kontrola PRED migráciou 0036 (len čítanie). Prvé štyri stĺpce majú byť t, posledný f (0036 ešte nebežala).
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0036_kontrola_pred.sql
-- server:    docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0036_kontrola_pred.sql
SELECT to_regprocedure('public.app_punch_allowed(uuid,timestamptz)') IS NOT NULL AS mam_0027,
       to_regprocedure('public.punches_active_guard()') IS NOT NULL AS mam_0030,
       (SELECT count(*) = 1 FROM regexp_matches(pg_get_functiondef('public.card_revoke(uuid)'::regprocedure), 'jsonb_build_object\(''card_id'', c\.id\)\);', 'g')) AS card_revoke_sedi,
       (SELECT count(*) = 1 FROM regexp_matches(pg_get_functiondef('public.kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamptz)'::regprocedure),
          'ELSIF public\.app_punch_allowed\(uid, _client_time\)', 'g')) AS offline_pin_sedi,
       to_regprocedure('public.punches_app_guard()') IS NOT NULL AS uz_je_0036;
-- Koho sa dotkne bod 2 (počty podľa organizácie): aktívni zamestnanci s vypnutým razením z aplikácie a z nich tí bez karty aj PIN-u (tí by nemali ako raziť).
SELECT left(p.organization_id::text, 8) AS org, count(*) AS vypnute_razenie_z_aplikacie,
       count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM public.employee_cards c WHERE c.user_id = p.id AND c.status = 'active')
                          AND NOT EXISTS (SELECT 1 FROM public.kiosk_pins k WHERE k.user_id = p.id)) AS z_toho_bez_karty_a_pinu
  FROM public.profiles p WHERE p.deactivated_at IS NULL AND NOT public.app_punch_allowed(p.id, now()) GROUP BY 1 ORDER BY 1;
