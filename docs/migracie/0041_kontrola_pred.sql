-- Kontrola PRED migráciou 0041 (len čítanie). Prvé dva stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0041_kontrola_pred.sql
-- srv1:      docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0041_kontrola_pred.sql
SELECT f.def IS NOT NULL AS mam_0039,
       COALESCE(position('a.date_to >= today - 31' IN f.def) > 0, false) AS funkcia_sedi,
       COALESCE(position('a.date_to >= (date_trunc(' IN f.def) > 0, false) AS uz_je_0041
  FROM (SELECT pg_get_functiondef(to_regprocedure('public.kiosk_absence(text,text,uuid,text,jsonb)')) AS def) f;
