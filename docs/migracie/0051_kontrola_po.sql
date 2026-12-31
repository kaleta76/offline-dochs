-- Kontrola PO migrácii 0051 (len čítanie): všetky tri stĺpce majú byť t.
SELECT NOT has_schema_privilege('authenticated', 'dochs_server', 'USAGE') AND NOT has_schema_privilege('anon', 'dochs_server', 'USAGE') AND NOT has_table_privilege('authenticated', 'dochs_server.alerts', 'SELECT') AS tabulky_chranene,
       has_function_privilege('authenticated', 'public.server_alert_get()', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.server_alert_set(text)', 'EXECUTE') AS prava_sedia,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
