-- Kontrola PO migrácii 0035 (len čítanie, nič nemení): funkcia je založená s očakávanými právami a nič iné sa nezmenilo.
-- Spustenie (vlastný server): docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0035_kontrola_po.sql
-- Spustenie (dev-linux): docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0035_kontrola_po.sql
-- Lovable Cloud: obsah vložte do SQL editora (len SELECT).
-- 1. Funkcia: očakávané SECURITY DEFINER = ano, prázdny search_path = ano, anon a authenticated môžu spustiť, PUBLIC nie.
SELECT p.oid::regprocedure::text AS funkcia, p.prosecdef AS security_definer,
       'search_path=""' = ANY (coalesce(p.proconfig, ARRAY[]::text[])) AS prazdny_search_path,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_moze,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_moze,
       NOT EXISTS (SELECT 1 FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE') AS public_nesmie
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'kiosk_terminal_config';
-- 2. Zostáva beze zmeny: kiosk_sync a kiosk_punch majú naďalej práva pre anon a authenticated.
SELECT p.proname AS funkcia, has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_moze
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('kiosk_sync', 'kiosk_punch') ORDER BY 1;
-- 3. Nové tabuľky ani stĺpce 0035 nezaložila: počet tabuliek v schéme public (porovnajte s kontrolou pred migráciou, ak sa spúšťala).
SELECT count(*) AS tabuliek_v_public FROM information_schema.tables WHERE table_schema = 'public';
