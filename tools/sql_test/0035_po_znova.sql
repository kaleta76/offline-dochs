-- Kontrola po opätovnom nasadení 0035: funkcia funguje a vráti rovnaký výsledok ako pred návratom.
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
SELECT t.kcfg(:'K1') AS r5 \gset
SELECT t.ok((:'r5'::jsonb ->> 'ord') = '2' AND (:'r5'::jsonb ->> 'config_version') = '2026.12.23.1915' AND :'r5' LIKE '%Školenie%' AND :'r5' NOT LIKE '%NEPUSTAT%', 'po opätovnom nasadení: kiosk dostane platnú verziu');
