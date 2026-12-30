-- Kontrola PO migrácii 0049 (len čítanie): všetky štyri stĺpce majú byť t.
SELECT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = to_regclass('public.hr_peer_keys')) AND NOT has_table_privilege('authenticated', 'public.hr_peer_keys', 'SELECT, INSERT, UPDATE, DELETE')
         AND NOT has_table_privilege('anon', 'public.hr_peer_keys', 'SELECT') AS tabulka_chranena,
       has_function_privilege('authenticated', 'public.hr_key_add(text,text,text)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.hr_key_add(text,text,text)', 'EXECUTE')
         AND NOT has_function_privilege('anon', 'public.hr_encryption_set(text,boolean)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.hr_transfer_overview()', 'EXECUTE') AS prava_sedia,
       position('hr_peer_keys' IN pg_get_functiondef('public.hr_transfer_overview()'::regprocedure)) > 0 AND NOT EXISTS (SELECT 1 FROM public.hr_streams s WHERE s.encrypted AND NOT EXISTS (SELECT 1 FROM public.hr_peer_keys k WHERE (k.organization_id, k.stream) = (s.organization_id, s.stream) AND k.revoked_at IS NULL)) AS funkcie_upravene,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
