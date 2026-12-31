-- Návrat migrácie 0043: odstráni funkciu my_approval_count. Opakovateľný, údaje sa nemenia; aplikácia potom značku pri „Môj tím“ neukáže.
DROP FUNCTION IF EXISTS public.my_approval_count();
NOTIFY pgrst, 'reload schema';
