-- Kontrola PRED migráciou 0042 (len čítanie). Prvé dva stĺpce majú byť t, posledný f.
-- dev-linux: docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0042_kontrola_pred.sql
-- server:    docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0042_kontrola_pred.sql
SELECT f.a IS NOT NULL AND f.b IS NOT NULL AS mam_0039,
       COALESCE(position('needs_approval, status, created_by)' IN f.a) > 0 AND position('ack_by = NULL, ack_at = NULL' IN f.b) > 0, false) AS funkcie_sedia,
       COALESCE(position('ack_by' IN f.a) > 0, false) AS uz_je_0042
  FROM (SELECT pg_get_functiondef(to_regprocedure('public.absence_create(uuid,uuid,uuid,text,date,date,int,text)')) AS a,
               pg_get_functiondef(to_regprocedure('public.absence_prolong(uuid,uuid,uuid,date)')) AS b) f;
