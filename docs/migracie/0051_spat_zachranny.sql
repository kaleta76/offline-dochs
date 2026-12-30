-- 0051 SPÄŤ: odstráni adresy na upozornenia, stav zálohy a tri funkcie. Opakovateľný. Skript upozornenia.sh najprv vypnite (bash upozornenia.sh odstran).
DROP FUNCTION IF EXISTS public.server_alert_get(), public.server_alert_set(text), public.server_alert_test();
DROP SCHEMA IF EXISTS dochs_server CASCADE;
NOTIFY pgrst, 'reload schema';
