-- 0053 SPÄŤ: vráti rolám práva na celú tabuľku profiles, ako ich mali vlastné servery pred 0053. Použite, len ak by Správa hlásila chybu práv. Opakovateľný.
GRANT ALL ON public.profiles TO anon, authenticated;
NOTIFY pgrst, 'reload schema';
