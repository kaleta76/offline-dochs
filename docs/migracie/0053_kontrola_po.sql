-- Kontrola PO migrácii 0053 (len čítanie): všetky tri stĺpce majú byť t. Potom má byť t t t t aj 0050_kontrola_po.sql.
SELECT NOT EXISTS (SELECT 1 FROM pg_attribute a CROSS JOIN (VALUES ('anon'), ('authenticated')) r(rola) WHERE a.attrelid = 'public.profiles'::regclass AND a.attnum > 0 AND NOT a.attisdropped
         AND has_column_privilege(r.rola, a.attrelid, a.attnum, 'UPDATE') AND NOT (r.rola = 'authenticated' AND a.attname IN ('department', 'sap_id', 'manager_id', 'daily_fund'))) AS zapis_obmedzeny,
       has_column_privilege('authenticated', 'public.profiles', 'department', 'UPDATE') AND has_column_privilege('authenticated', 'public.profiles', 'sap_id', 'UPDATE')
         AND has_column_privilege('authenticated', 'public.profiles', 'manager_id', 'UPDATE') AND has_column_privilege('authenticated', 'public.profiles', 'daily_fund', 'UPDATE') AS sprava_smie,
       (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.profiles'::regclass) AS rls_zapnute;
