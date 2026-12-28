-- Kontrola PO migrácii 0044 (len čítanie): všetkých päť stĺpcov má byť t.
SELECT NOT has_table_privilege('authenticated', 'public.punches', 'INSERT') AND NOT has_column_privilege('authenticated', 'public.punches', 'id', 'INSERT')
         AND NOT has_any_column_privilege('anon', 'public.punches', 'INSERT') AS id_neurci_klient,
       (SELECT bool_and(has_column_privilege('authenticated', 'public.punches', c, 'INSERT')) FROM unnest(ARRAY['client_uuid', 'user_id', 'code', 'direction', 'client_time', 'device', 'device_token', 'source']) c)
         AND has_sequence_privilege('authenticated', 'public.punches_id_seq', 'USAGE') AS aplikacia_smie_razit,
       position('10 minutes' IN pg_get_functiondef('public.punches_app_guard()'::regprocedure)) > 0
         AND EXISTS (SELECT 1 FROM pg_trigger g WHERE g.tgrelid = 'public.punches'::regclass AND g.tgname = 'c_punches_app_guard' AND g.tgenabled = 'O') AS hranice_casu,
       (SELECT p.with_check LIKE '%Europe/Bratislava%' AND p.with_check LIKE '%can_approve_for%' FROM pg_policies p WHERE p.tablename = 'month_closures' AND p.policyname = 'closures insert') AS uzavierka_len_skonceny_mesiac,
       position('me.deactivated_at' IN pg_get_functiondef('public.approval_basis(uuid)'::regprocedure)) > 0
         AND position('hc.user_id = ex.user_id' IN pg_get_functiondef('public.kiosk_punch(text,text,text,text,uuid,timestamptz)'::regprocedure)) > 0
         AND position('pu.client_time = _at' IN pg_get_functiondef('public.kiosk_correction_insert(uuid,text,text,timestamptz,text)'::regprocedure)) > 0 AS funkcie_upravene;
