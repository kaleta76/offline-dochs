-- Kontrola PO migrácii 0036 (len čítanie): všetkých päť stĺpcov má byť t.
SELECT position('card_revoked' IN pg_get_functiondef('public.card_revoke(uuid)'::regprocedure)) > 0 AS karta_zrusi_pin,
       position('p_fail >= 15 OR' IN pg_get_functiondef('public.kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamptz)'::regprocedure)) > 0 AS trvaly_zamok_aj_bez_siete,
       EXISTS (SELECT 1 FROM pg_trigger g WHERE g.tgrelid = 'public.punches'::regclass AND g.tgname = 'c_punches_app_guard' AND g.tgenabled = 'O') AS spustac_zapnuty,
       NOT has_function_privilege('anon', 'public.punches_app_guard()', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.punches_app_guard()', 'EXECUTE') AS spustac_nevola_klient,
       has_function_privilege('service_role', 'public.kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamptz)', 'EXECUTE')
         AND NOT has_function_privilege('anon', 'public.kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamptz)', 'EXECUTE')
         AND NOT has_function_privilege('anon', 'public.card_revoke(uuid)', 'EXECUTE') AS prava_ostali;
