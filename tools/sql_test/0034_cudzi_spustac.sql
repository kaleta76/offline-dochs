-- Cudzí spúšťač s rovnakým názvom ako náš (test odmietnutia): migrácia 0034 ho nesmie prepísať.
CREATE FUNCTION public.cudzia_funkcia() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NULL; END $$;
CREATE TRIGGER settings_versions_access_codes AFTER INSERT ON public.settings_versions FOR EACH ROW EXECUTE FUNCTION public.cudzia_funkcia();
