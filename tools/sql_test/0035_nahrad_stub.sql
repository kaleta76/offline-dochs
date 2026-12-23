-- Reťazec kiosku (0024_priprava) zakladá náhradnú tabuľku settings_versions bez stĺpcov, ktoré potrebuje 0035. Skôr než sa nahrá skutočná (priamo zo súboru 0022),
-- náhradná sa zmaže; nič na nej nezávisí (funkcie ju hľadajú podľa mena).
DROP TABLE public.settings_versions;
