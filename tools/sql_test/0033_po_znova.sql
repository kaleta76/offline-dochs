-- Kontrola po opätovnom nasadení 0033 po návrate: kódy sú späť, tentoraz s východiskovými hodnotami aj v organizácii A (ručná úprava sa návratom stratila, ako je v skripte uvedené).
SELECT t.ok((SELECT count(*) FROM public.absence_codes) = 9, 'znova: absence_codes má 9 kódov');
SELECT t.ok((SELECT count(*) FROM public.organization_codes WHERE code IN ('LUNCH', 'ERRAND') AND sap_code IN ('0510', 'ERRAND')) = 4, 'znova: obe organizácie majú oba kódy s východiskovými hodnotami');
SELECT 'HOTOVO: kontrola po opätovnom nasadení 0033 prešla' AS vysledok;
