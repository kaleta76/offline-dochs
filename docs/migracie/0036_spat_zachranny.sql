-- 0036 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0036. Opakovateľný (aj tam, kde 0036 nikdy nebežala).
-- Zruší spúšťač c_punches_app_guard a jeho funkciu a vráti card_revoke a kiosk_offline_pin_punch (opačná náhrada presného textu; ak nesedí, skončí chybou a nič nezmení).
-- Čo ostane: PIN-y a kódy zrušené spolu s kartou sa nevrátia, audit ostáva. Pozor: vrátia sa aj tri slabé miesta, ktoré 0036 opravila.
DROP TRIGGER IF EXISTS c_punches_app_guard ON public.punches;
DROP FUNCTION IF EXISTS public.punches_app_guard();
DO $spat$
DECLARE def text; a int; b int;
BEGIN
  def := pg_get_functiondef('public.card_revoke(uuid)'::regprocedure);
  IF position('card_revoked' IN def) > 0 THEN
    a := position(E'\n  -- 0036: s kartou' IN def);
    b := position('EXISTS (SELECT 1 FROM v);' IN def);
    IF a = 0 OR b < a THEN RAISE EXCEPTION 'Návrat 0036: card_revoke má inú podobu, než sa očakávalo. Nič sa nezmenilo.'; END IF;
    EXECUTE left(def, a - 1) || substr(def, b + length('EXISTS (SELECT 1 FROM v);'));
  END IF;
  def := pg_get_functiondef('public.kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamptz)'::regprocedure);
  IF position('ELSIF p_fail >= 15 OR public.app_punch_allowed' IN def) > 0 THEN
    EXECUTE replace(def, 'ELSIF p_fail >= 15 OR public.app_punch_allowed', 'ELSIF public.app_punch_allowed');
  END IF;
END
$spat$;
NOTIFY pgrst, 'reload schema';
