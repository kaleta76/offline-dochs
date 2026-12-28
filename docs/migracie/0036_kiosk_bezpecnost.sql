-- 0036: kiosk, tri bezpečnostné opravy (rozhodnuté 28. 12. 2026, claude/kiosk-stav-bezpecnost-a-dokoncenie-28-12-2026.md v projekte).
--
-- Čo sa mení:
--   1. card_revoke: zrušenie karty zruší aj kiosk PIN držiteľa, otvorený kód na PIN a nepoužité vstupenky z prihlásenia PIN-om. Doteraz PIN zrušenie karty prežil: kto si na
--      chvíľu požičal kartu bez PIN-u, nastavil si vlastný PIN a prihlasoval sa ním ďalej. Zruší sa vždy, aj keď má zamestnanec druhú kartu; nový PIN si nastaví kartou alebo kódom.
--      Do audit_log ide k „card.revoked“ navyše „kiosk.pin_reset“ s údajom via = card_revoked (len ak PIN alebo kód existoval).
--   2. Spúšťač c_punches_app_guard na punches: priame razenie z aplikácie (zdroj terminal, zapisuje ho sám zamestnanec, nejde z kiosku) sa odmietne, keď má zamestnanec
--      „razenie z aplikácie“ vypnuté (app_punch_allowed z 0027). Razenie s časom PRED vypnutím (čakalo vo fronte zariadenia) sa prijme ako doteraz.
--      Odmietnutie je výnimka P0001: aplikácia razenie odloží v zariadení ako odmietnuté a nič sama nezahodí; zamestnanec podá žiadosť o opravu.
--   3. kiosk_offline_pin_punch: PIN zamknutý po 15 chybách „do zrušenia správcom“ neplatí ani pri razení bez siete; položka skončí ako nepotvrdená (not_allowed) a zamestnanec
--      z nej môže požiadať o doplnenie. Odpoveď ostáva „accepted“. Dočasný 15-minútový zámok (5 a 10 chýb) razenie bez siete neblokuje, ako bolo rozhodnuté 16. 12.
--
-- Čo sa NEMENÍ: tabuľky a stĺpce, politiky a práva na punches, punches_chain a hash reťaz, export, contract/, access/, razenie kartou (kiosk_punch), prihlásenie PIN-om, opravy
-- (zdroj correction), import neskorých razení správcom (0019: zapisuje ho správca, nie zamestnanec) ani prenos organizácie (spúšťače používateľov pri importe vypína).
-- Už zapísané razenia sa nemenia. Vplyv na punches: niektoré NOVÉ riadky sa nezapíšu (bod 2 a 3); na profiles žiadny.
--
-- Funkcie sa upravujú náhradou presného textu v AKTUÁLNEJ definícii (ako v 0032); ak text nesedí, migrácia skončí chybou a nič nezmení.
-- Predpoklady: 0027, 0028, 0030. Opakovateľná. PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md). Návrat: 0036_spat_zachranny.sql.
-- Spúšťa sa cez psql ako jedna transakcia (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.
DO $predpoklady$
BEGIN
  IF to_regprocedure('public.app_punch_allowed(uuid,timestamptz)') IS NULL OR to_regclass('public.kiosk_pin_invites') IS NULL OR to_regprocedure('public.card_revoke(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0036 potrebuje migrácie 0024 a 0027 (kiosk a kiosk PIN). Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('public.kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamptz)') IS NULL OR to_regprocedure('public.punches_active_guard()') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0036 potrebuje migrácie 0028 a 0030 (PIN bez siete, deaktivácia účtu). Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

DO $uprava$
DECLARE def text; stary text; novy text; nazov text; pocet int; i int;
BEGIN
  FOR i IN 1 .. 2 LOOP
    IF i = 1 THEN
      nazov := 'card_revoke';
      def := pg_get_functiondef('public.card_revoke(uuid)'::regprocedure);
      CONTINUE WHEN position('card_revoked' IN def) > 0;
      stary := $t$jsonb_build_object('card_id', c.id));$t$;
      novy := stary || $t$
  -- 0036: s kartou zaniká aj kiosk PIN, otvorený kód a nepoužitá vstupenka (PIN mohol nastaviť ten, kto mal cudziu kartu)
  DELETE FROM public.kiosk_logins l WHERE l.user_id = c.user_id AND l.used_at IS NULL;
  WITH p AS (DELETE FROM public.kiosk_pins x WHERE x.user_id = c.user_id RETURNING 1), v AS (DELETE FROM public.kiosk_pin_invites i WHERE i.user_id = c.user_id RETURNING 1)
  INSERT INTO public.audit_log (actor, action, target, details)
  SELECT auth.uid(), 'kiosk.pin_reset', c.user_id::text, jsonb_build_object('via', 'card_revoked', 'card_id', c.id) WHERE EXISTS (SELECT 1 FROM p) OR EXISTS (SELECT 1 FROM v);$t$;
    ELSE
      nazov := 'kiosk_offline_pin_punch';
      def := pg_get_functiondef('public.kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamptz)'::regprocedure);
      CONTINUE WHEN position('p_fail >= 15' IN def) > 0;
      stary := 'ELSIF public.app_punch_allowed(uid, _client_time)';
      novy := 'ELSIF p_fail >= 15 OR public.app_punch_allowed(uid, _client_time)';
    END IF;
    pocet := (length(def) - length(replace(def, stary, ''))) / length(stary);
    IF pocet <> 1 THEN
      RAISE EXCEPTION 'Migrácia 0036: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
    END IF;
    EXECUTE replace(def, stary, novy);
  END LOOP;
END
$uprava$;

CREATE OR REPLACE FUNCTION public.punches_app_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.source = 'terminal' AND auth.uid() = NEW.user_id AND COALESCE(current_setting('dochs.kiosk_id', true), '') = ''
     AND NOT public.app_punch_allowed(NEW.user_id, NEW.client_time) THEN
    RAISE EXCEPTION 'Razenie z aplikácie je vypnuté. Razte na kiosku alebo podajte žiadosť o opravu.';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.punches_app_guard() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS c_punches_app_guard ON public.punches;
CREATE TRIGGER c_punches_app_guard BEFORE INSERT ON public.punches FOR EACH ROW EXECUTE FUNCTION public.punches_app_guard();

NOTIFY pgrst, 'reload schema';
-- Kontrola po spustení: docs/migracie/0036_kontrola_po.sql (všade t).
