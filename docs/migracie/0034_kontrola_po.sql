-- Kontrola PO prijatí konfigurácie z Accessu s migráciou 0034 (len čítanie, nič nemení): čo spúšťač založil, komu a čo sa zapísalo do auditu.
-- Výstup obsahuje len identifikátory kódov, názvy tlačidiel z Accessu, verzie konfigurácie a počty; žiadne osobné čísla, PIN-y ani údaje o osobách.
-- Parametre: skrátené id (prvých 8 znakov) skúšanej organizácie a organizácie, ktorá sa meniť nesmie (napr. domáca).
-- Spustenie (dev-linux, vlastný server s `docker exec -i supabase-db`):
--   docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -v org1=XXXXXXXX -v org2=YYYYYYYY -f - < docs/migracie/0034_kontrola_po.sql
-- Lovable Cloud: v SQL editore nahraďte :'org1' a :'org2' hodnotami v úvodzovkách (napr. '6fbaffca') alebo zadajte do hornej dvojice SELECT.
\echo
\echo '== 1. Spoločný číselník absence_codes (nové kódy majú sap_code = name = kód)'
SELECT code, sap_code, name, calc_type, counts, sort FROM public.absence_codes ORDER BY sort, code;
\echo '== 2. Číselník skúšanej organizácie (org1)'
SELECT code, sap_code, name, calc_type, counts, sort FROM public.organization_codes WHERE organization_id::text LIKE :'org1' || '%' ORDER BY sort, code;
\echo '== 3. Organizácia, ktorá sa meniť nesmie (org2): počet riadkov a odtlačok musia byť pred aj po rovnaké'
SELECT count(*) AS riadkov, md5(string_agg(c::text, '|' ORDER BY c.code)) AS odtlacok FROM public.organization_codes c WHERE c.organization_id::text LIKE :'org2' || '%';
\echo '== 4. Audit zakladania kódov z Accessu (organization = riadky organizácie, common = riadky spoločného číselníka)'
SELECT a.id, a.at, left(a.target, 8) AS org, a.details FROM public.audit_log a WHERE a.action = 'codes.created_from_access' ORDER BY a.id;
\echo '== 5. Verzie z Accessu skúšanej organizácie a počet kódov v ich mape tlačidiel'
SELECT v.ord, v.config_version, CASE WHEN jsonb_typeof(v.config -> 'terminal_code_map') = 'array' THEN jsonb_array_length(v.config -> 'terminal_code_map') END AS kodov_v_mape
  FROM public.settings_versions v WHERE v.origin = 'access' AND v.organization_id::text LIKE :'org1' || '%' ORDER BY v.ord;
\echo '== 6. Kódy z mapy najnovšej verzie, ktoré chýbajú v číselníkoch (po prijatí má byť prázdne)'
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
  FROM kody k LEFT JOIN public.absence_codes a ON a.code = k.code LEFT JOIN public.organization_codes c ON c.organization_id = k.organization_id AND c.code = k.code
 WHERE a.code IS NULL OR c.code IS NULL ORDER BY 1, 3;
\echo '== 7. Razenia a opravy skúšanej organizácie podľa kódu a zdroja (len počty)'
SELECT 'razenie' AS druh, p.code, p.source::text AS zdroj, count(*) AS pocet
  FROM public.punches p JOIN public.profiles pr ON pr.id = p.user_id WHERE pr.organization_id::text LIKE :'org1' || '%' GROUP BY p.code, p.source
UNION ALL
SELECT 'oprava', c.code, NULL, count(*) FROM public.corrections c JOIN public.profiles pr ON pr.id = c.user_id WHERE pr.organization_id::text LIKE :'org1' || '%' GROUP BY c.code
ORDER BY 1, 2, 3;
