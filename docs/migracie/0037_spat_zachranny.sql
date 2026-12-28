-- 0037 SPÄŤ: ZÁCHRANNÝ skript, vráti databázu do stavu pred migráciou 0037 (schvaľovanie na kiosku). Opakovateľný.
-- Zruší šesť funkcií, zmaže schvaľovacie vstupenky (platia najviac 5 minút) a vráti pôvodné obmedzenie kiosk_logins.method.
-- Rozhodnutia urobené na kiosku, ich razenia aj audit ostávajú. Kiosk potom tlačidlo na schvaľovanie neukáže.
DROP FUNCTION IF EXISTS public.kiosk_approval_decide(text, text, uuid, text, uuid, boolean);
DROP FUNCTION IF EXISTS public.kiosk_approval_list(text, text, uuid);
DROP FUNCTION IF EXISTS public.kiosk_approval_login(text, text, text);
DROP FUNCTION IF EXISTS public.kiosk_approval_info(text, text);
DROP FUNCTION IF EXISTS public.kiosk_approver(public.kiosks, text, uuid);
DROP FUNCTION IF EXISTS public.kiosk_approval_team(uuid, uuid);
DELETE FROM public.kiosk_logins WHERE method = 'approval';
ALTER TABLE public.kiosk_logins DROP CONSTRAINT IF EXISTS kiosk_logins_method_check;
ALTER TABLE public.kiosk_logins ADD CONSTRAINT kiosk_logins_method_check CHECK (method IN ('pin', 'phone'));
NOTIFY pgrst, 'reload schema';
