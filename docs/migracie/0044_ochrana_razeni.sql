-- 0044: opravy z auditu 29. 12. 2026 (claude/audit-hybrid-cast-A.md a -B.md: A1, A2, A3, A4, B2).
--
-- Čo sa zmení:
--   1. punches, právo INSERT prihláseného (A1): namiesto celej tabuľky len osem stĺpcov, ktoré posiela aplikácia (client_uuid, user_id, code, direction, client_time, device,
--      device_token, source). Zamestnanec si dovtedy vedel zvoliť vlastné id; všetky jeho ďalšie razenia naň nadväzovali a import mesiaca v Accesse sa zastavil pre celú firmu.
--      Pokus o iný stĺpec skončí chybou práv (42501).
--   2. Spúšťač c_punches_app_guard (A2), len priame razenie z aplikácie: čas viac než 10 minút dopredu sa odmietne (ako na kiosku) a pri VYPNUTOM razení z aplikácie sa razenie
--      s časom pred vypnutím prijme len do 14 dní dozadu (ako na kiosku). Zapnuté razenie z aplikácie nemá hranicu dozadu: dlho odpojený mobil o razenia nepríde, odchýlku ukáže HR.
--   3. Politika „closures insert“ (A3): uzavrieť v aplikácii sa dá len mesiac, ktorý sa už skončil (Bratislava). Uzavretý bežiaci mesiac odmietal razenia z kiosku.
--   4. approval_basis (A4): deaktivovaný účet nesmie schvaľovať ani počas zvyšku platnosti prihlasovacieho tokenu.
--   5. kiosk_punch (B2): už zapísané razenie, ktoré pošle znovu spárovaný kiosk (iný kiosk_id), vráti „duplicate“, ak sedí držiteľ karty, kód, smer aj čas. Inak „bad_request“ ako doteraz.
--      kiosk_correction_insert (B2): žiadosť o doplnenie razenia, ktoré už v tom istom čase, s tým istým kódom a smerom existuje, vráti „duplicate“.
--
-- Vplyv: tabuľky a stĺpce, hash reťaz (punches_chain), export, contract/ ani access/ sa nemenia. Už zapísané razenia a uzávierky sa nemenia. profiles sa nemení.
-- Riziká: starý klient, ktorý by vkladal iný stĺpec, by dostal chybu práv; aplikácia od migrácie 0003 vkladá len uvedené stĺpce. Aplikácia odmietnuté razenie (bod 2) odloží
--   a neposiela dookola; po odmietnutí pre čas dopredu ho možno po oprave hodín odoslať tlačidlom „Odoslať teraz“.
-- Funkcie sa upravujú náhradou presného textu v AKTUÁLNEJ definícii (ako v 0032 a 0036); ak text nesedí, migrácia skončí chybou a nič nezmení.
-- Predpoklady: 0030, 0032, 0036. Opakovateľná. PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md). Poradie voči aplikácii je ľubovoľné. Návrat: 0044_spat_zachranny.sql.
-- Spúšťa sa cez psql ako jedna transakcia (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.
DO $predpoklady$
BEGIN
  IF to_regprocedure('public.punches_app_guard()') IS NULL OR to_regprocedure('public.approval_basis(uuid)') IS NULL OR to_regprocedure('public.punches_active_guard()') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0044 potrebuje migrácie 0030, 0032 a 0036. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- 1. práva na stĺpce
REVOKE INSERT ON public.punches FROM PUBLIC, anon, authenticated;
GRANT INSERT (client_uuid, user_id, code, direction, client_time, device, device_token, source) ON public.punches TO authenticated;

-- 2. spúšťač razenia z aplikácie (spúšťač z 0036 ostáva, mení sa len funkcia)
CREATE OR REPLACE FUNCTION public.punches_app_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.source = 'terminal' AND auth.uid() = NEW.user_id AND COALESCE(current_setting('dochs.kiosk_id', true), '') = '' THEN
    IF NEW.client_time > now() + interval '10 minutes' THEN
      RAISE EXCEPTION 'Čas razenia je v budúcnosti. Skontrolujte hodiny zariadenia a odošlite razenie znova.';
    END IF;
    IF NOT public.app_punch_allowed(NEW.user_id, NEW.client_time)
       OR (NEW.client_time < now() - interval '14 days' AND NOT public.app_punch_allowed(NEW.user_id, now())) THEN
      RAISE EXCEPTION 'Razenie z aplikácie je vypnuté. Razte na kiosku alebo podajte žiadosť o opravu.';
    END IF;
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.punches_app_guard() FROM PUBLIC, anon, authenticated;

-- 3. uzávierka v aplikácii len za skončený mesiac
ALTER POLICY "closures insert" ON public.month_closures
  WITH CHECK (closed_by = auth.uid() AND public.can_approve_for(user_id)
    AND (make_date(year, month, 1) + interval '1 month') <= (now() AT TIME ZONE 'Europe/Bratislava'));

-- 4. a 5. funkcie
DO $uprava$
DECLARE def text; stary text; novy text; fn regprocedure; znacka text; pocet int; i int;
BEGIN
  FOR i IN 1 .. 4 LOOP
    IF i = 1 THEN
      fn := 'public.approval_basis(uuid)'::regprocedure; znacka := 'me.deactivated_at';
      stary := 'IF uid IS NULL OR org IS NULL OR _emp IS NULL THEN RETURN NULL; END IF;';
      novy := stary || E'\n  IF EXISTS (SELECT 1 FROM public.profiles me WHERE me.id = uid AND me.deactivated_at IS NOT NULL) THEN RETURN NULL; END IF;';
    ELSIF i = 2 THEN
      fn := 'public.kiosk_punch(text,text,text,text,uuid,timestamptz)'::regprocedure; znacka := 'hc.user_id = ex.user_id';
      stary := E'    RETURN jsonb_build_object(''result'', ''bad_request'');\n  END IF;\n  IF NOT EXISTS (SELECT 1 FROM public.absence_codes';
      novy := E'    IF ex.code = _code AND ex.direction = _direction AND ex.client_time = _client_time\n'
        || E'       AND EXISTS (SELECT 1 FROM public.employee_cards hc WHERE hc.organization_id = k.organization_id AND hc.card_fp = _fp AND hc.user_id = ex.user_id) THEN\n'
        || E'      RETURN jsonb_build_object(''result'', ''duplicate'', ''punch_id'', ex.id);\n    END IF;\n' || stary;
    ELSIF i = 3 THEN
      fn := 'public.kiosk_punch(text,text,text,text,uuid,timestamptz)'::regprocedure; znacka := 'x.kiosk_id, x.user_id, x.code';
      stary := 'SELECT x.id, x.kiosk_id INTO ex';
      novy := 'SELECT x.id, x.kiosk_id, x.user_id, x.code, x.direction, x.client_time INTO ex';
    ELSE
      fn := 'public.kiosk_correction_insert(uuid,text,text,timestamptz,text)'::regprocedure; znacka := 'pu.client_time = _at';
      stary := E'    RETURN ''duplicate'';\n  END IF;\n';
      novy := stary || E'  IF EXISTS (SELECT 1 FROM public.punches pu WHERE pu.user_id = _uid AND pu.client_time = _at AND pu.code = _code AND pu.direction = _direction AND pu.voided_at IS NULL) THEN\n'
        || E'    RETURN ''duplicate'';\n  END IF;\n';
    END IF;
    def := pg_get_functiondef(fn);
    CONTINUE WHEN position(znacka IN def) > 0;
    pocet := (length(def) - length(replace(def, stary, ''))) / length(stary);
    IF pocet <> 1 THEN
      RAISE EXCEPTION 'Migrácia 0044: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', fn, pocet;
    END IF;
    EXECUTE replace(def, stary, novy);
  END LOOP;
END
$uprava$;

NOTIFY pgrst, 'reload schema';
-- Kontrola po spustení: docs/migracie/0044_kontrola_po.sql (všade t).
