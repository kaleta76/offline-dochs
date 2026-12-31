-- Kontrola PRED migráciou 0034 (len čítanie, nič nemení): aký je stav spúšťača a číselníkov a čo by sa pri najbližšom Prijať založilo.
-- Spustenie (vlastný server): docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0034_kontrola_pred.sql
-- Spustenie (dev-linux): docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0034_kontrola_pred.sql
-- Lovable Cloud: obsah vložte do SQL editora (len SELECT).
-- 1. Spúšťače na settings_versions: očakávané pred migráciou len settings_versions_immutable (po nej aj settings_versions_access_codes).
SELECT t.tgname AS spustac, CASE t.tgenabled WHEN 'O' THEN 'zapnuty' WHEN 'D' THEN 'VYPNUTY' ELSE t.tgenabled::text END AS stav
  FROM pg_trigger t WHERE t.tgrelid = 'public.settings_versions'::regclass AND NOT t.tgisinternal ORDER BY 1;
-- 2. Spoločný číselník: počet kódov (strop spúšťača je 300) a základné kódy z 0033.
SELECT (SELECT count(*) FROM public.absence_codes) AS kodov_v_absence_codes,
       (SELECT count(*) FROM public.absence_codes WHERE code IN ('LUNCH', 'ERRAND')) AS lunch_errand_z_0033_ma_byt_2;
-- 3. Čo chýba v najnovšej verzii z Accessu každej organizácie (len identifikátor organizácie a kódy): migrácia ich spätne nezaloží, založia sa pri najbližšom Prijať.
WITH posledna AS (
  SELECT DISTINCT ON (v.organization_id) v.organization_id, v.config_version, v.config
    FROM public.settings_versions v WHERE v.origin = 'access' ORDER BY v.organization_id, v.ord DESC
), kody AS (
  SELECT p.organization_id, p.config_version, x.value ->> 'code' AS code
    FROM posledna p, jsonb_array_elements(CASE WHEN jsonb_typeof(p.config -> 'terminal_code_map') = 'array' THEN p.config -> 'terminal_code_map' ELSE '[]'::jsonb END) AS x(value)
   WHERE jsonb_typeof(x.value) = 'object' AND (x.value ->> 'code') ~ '^[A-Z][A-Z0-9_]{0,19}$'
)
SELECT left(k.organization_id::text, 8) AS org, k.config_version, k.code,
       CASE WHEN a.code IS NULL THEN 'chýba v absence_codes' ELSE 'je v absence_codes' END AS spolocny_ciselnik,
       CASE WHEN c.code IS NULL THEN 'chýba v organization_codes' ELSE 'je v organization_codes' END AS ciselnik_organizacie
  FROM kody k
  LEFT JOIN public.absence_codes a ON a.code = k.code
  LEFT JOIN public.organization_codes c ON c.organization_id = k.organization_id AND c.code = k.code
 WHERE a.code IS NULL OR c.code IS NULL
 ORDER BY 1, 3;
