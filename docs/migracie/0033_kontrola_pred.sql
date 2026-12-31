-- Kontrola PRED migráciou 0033 (len čítanie, nič nemení): aké sú kódy LUNCH a ERRAND v tejto databáze a čo by migrácia urobila.
-- Spustenie (vlastný server): docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0033_kontrola_pred.sql
-- Spustenie (dev-linux): docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0033_kontrola_pred.sql
-- Lovable Cloud: obsah vložte do SQL editora (len SELECT).
-- 1. Kódy v spoločnom číselníku: ktoré z dvoch kódov tam sú a s akými hodnotami (migrácia existujúci riadok neprepíše).
SELECT k.code,
       CASE WHEN a.code IS NULL THEN 'chýba: migrácia ho doplní' ELSE 'je' END AS v_absence_codes,
       a.sap_code, a.name, a.calc_type, a.counts, a.sort
  FROM (VALUES ('LUNCH'), ('ERRAND')) AS k(code)
  LEFT JOIN public.absence_codes a ON a.code = k.code
 ORDER BY k.code;
-- 2. Po organizáciách (len skrátený odtlačok identifikátora): ktorá organizácia kód má a ktorá by ho dostala.
SELECT left(o.id::text, 8) AS org, k.code,
       CASE WHEN c.code IS NULL THEN 'chýba: migrácia ho doplní' ELSE 'je' END AS v_organization_codes,
       c.sap_code, c.name
  FROM public.organizations o
 CROSS JOIN (VALUES ('LUNCH'), ('ERRAND')) AS k(code)
  LEFT JOIN public.organization_codes c ON c.organization_id = o.id AND c.code = k.code
 ORDER BY 1, 2;
-- 3. Používanie kódov (počty, nie obsah): razenia a opravy s týmito kódmi. Ak je tu číslo väčšie ako 0 pri kóde, ktorý v absence_codes chýba, údaje sú nekonzistentné: pošlite výpis.
SELECT 'punches' AS tabulka, code, count(*) AS pocet FROM public.punches WHERE code IN ('LUNCH', 'ERRAND') GROUP BY code
UNION ALL
SELECT 'corrections', code, count(*) FROM public.corrections WHERE code IN ('LUNCH', 'ERRAND') GROUP BY code
 ORDER BY 1, 2;
-- 4. Prebiehajúci prenos organizácie (export): ak tu je riadok, migrácia 0033 sa odmietne. Očakávané: žiadny riadok.
SELECT t.state FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported');
