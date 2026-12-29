-- Kontrola PO migrácii 0047 (len čítanie): všetky štyri stĺpce majú byť t.
SELECT (SELECT bool_and(c.relrowsecurity) AND count(*) = 2 FROM pg_class c WHERE c.oid IN (to_regclass('public.hr_streams'), to_regclass('public.hr_batches')))
         AND NOT has_table_privilege('authenticated', 'public.hr_batches', 'SELECT, INSERT, UPDATE, DELETE') AND NOT has_table_privilege('anon', 'public.hr_batches', 'SELECT')
         AND NOT has_table_privilege('authenticated', 'public.hr_streams', 'SELECT, INSERT, UPDATE, DELETE') AS tabulky_chranene,
       has_function_privilege('authenticated', 'public.hr_batch_prepare(text)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.hr_batch_prepare(text)', 'EXECUTE')
         AND NOT has_function_privilege('anon', 'public.hr_transfer_overview()', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.hr_stream_lock(uuid,text)', 'EXECUTE')
         AND NOT has_function_privilege('authenticated', 'public.hr_pending_receipts(uuid,text)', 'EXECUTE') AND has_function_privilege('anon', 'public.kiosk_queue_report(text,int)', 'EXECUTE') AS prava_sedia,
       public.hr_receipt_code('ba7c0000-0000-4000-8000-000000000012', repeat('a', 64), 'PROCESSED') = '0S4PP-HDPXK' AS kod_sedi,
       cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0 AS prenos_pokryty;
