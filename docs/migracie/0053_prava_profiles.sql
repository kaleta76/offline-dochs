-- 0053: priamy zápis do tabuľky zamestnancov (profiles) len do štyroch stĺpcov, ktoré upravuje Správa. Nález z kontroly po 0050 na dev-linux, 30. 12. 2026.
--
-- Prečo: na vlastných serveroch majú role aplikácie po obnove databázy práva na celú tabuľku, hoci migrácia 0004 ich obmedzila na štyri stĺpce.
--   RLS stále pustí len správcu vlastnej organizácie, ten však mohol cez API zmeniť aj voľbu „neeviduje dochádzku“, zástupcu alebo deaktiváciu bez kontrol a zápisu, ktoré robia funkcie.
-- Čo sa mení: rolám anon a authenticated sa odoberú práva na zápis a mazanie, authenticated dostane späť UPDATE stĺpcov department, sap_id, manager_id a daily_fund.
-- Čo sa nemení: čítanie, RLS, funkcie (bežia s právami vlastníka), service_role, údaje. Aplikácia iné stĺpce priamo nezapisuje.
-- Riziká: vlastný nástroj, ktorý by pod prihlásením správcu priamo menil iný stĺpec, dostane chybu práv.
--
-- Predpoklady: 0004. Opakovateľná. PRED SPUSTENÍM: záloha. Poradie voči aplikácii je ľubovoľné. Po obnove databázy zo zálohy ju spustite znova. Návrat: 0053_spat_zachranny.sql.
-- Spúšťa sa cez psql (-1), nikdy nie na Lovable Cloud bez súhlasu vlastníka.

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.profiles FROM PUBLIC, anon, authenticated;
GRANT UPDATE (department, sap_id, manager_id, daily_fund) ON public.profiles TO authenticated;

-- Odobratie sa týka len práv, ktoré udelil vlastník tabuľky; iné by ticho ostali, preto sa výsledok overí tu.
DO $overenie$
DECLARE zle text;
BEGIN
  SELECT string_agg(r.rola || ': ' || a.attname, ', ' ORDER BY r.rola, a.attnum) INTO zle
    FROM pg_attribute a CROSS JOIN (VALUES ('anon'), ('authenticated')) r(rola)
   WHERE a.attrelid = 'public.profiles'::regclass AND a.attnum > 0 AND NOT a.attisdropped
     AND has_column_privilege(r.rola, a.attrelid, a.attnum, 'UPDATE') <> (r.rola = 'authenticated' AND a.attname IN ('department', 'sap_id', 'manager_id', 'daily_fund'));
  IF zle IS NOT NULL OR has_table_privilege('authenticated', 'public.profiles', 'INSERT, DELETE, TRUNCATE') OR has_table_privilege('anon', 'public.profiles', 'INSERT, DELETE, TRUNCATE') THEN
    RAISE EXCEPTION 'Migrácia 0053: práva na profiles nesedia (%). Nič sa nezmenilo. Pošlite výpis \dp public.profiles.', COALESCE(zle, 'vkladanie alebo mazanie');
  END IF;
END
$overenie$;

NOTIFY pgrst, 'reload schema';
