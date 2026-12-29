-- 0044 SPÄŤ: vráti práva, spúšťač, politiku a tri funkcie do stavu pred migráciou 0044. Opakovateľný (aj tam, kde 0044 nebežala). Údaje sa nemenia.
-- Pozor: vrátia sa aj slabé miesta, ktoré 0044 opravila. Spúšťa sa pred 0036_spat_zachranny.sql a 0032_spat_zachranny.sql.
REVOKE INSERT (client_uuid, user_id, code, direction, client_time, device, device_token, source) ON public.punches FROM authenticated;
GRANT INSERT ON public.punches TO authenticated;
CREATE OR REPLACE FUNCTION public.punches_app_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.source = 'terminal' AND auth.uid() = NEW.user_id AND COALESCE(current_setting('dochs.kiosk_id', true), '') = ''
     AND NOT public.app_punch_allowed(NEW.user_id, NEW.client_time) THEN
    RAISE EXCEPTION 'Razenie z aplikácie je vypnuté. Razte na kiosku alebo podajte žiadosť o opravu.';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.punches_app_guard() FROM PUBLIC, anon, authenticated;
ALTER POLICY "closures insert" ON public.month_closures WITH CHECK (closed_by = auth.uid() AND public.can_approve_for(user_id));
DO $spat$
DECLARE def text;
BEGIN
  def := pg_get_functiondef('public.approval_basis(uuid)'::regprocedure);
  IF position('me.deactivated_at' IN def) > 0 THEN
    EXECUTE replace(def, E'\n  IF EXISTS (SELECT 1 FROM public.profiles me WHERE me.id = uid AND me.deactivated_at IS NOT NULL) THEN RETURN NULL; END IF;', '');
  END IF;
  def := pg_get_functiondef('public.kiosk_punch(text,text,text,text,uuid,timestamptz)'::regprocedure);
  IF position('hc.user_id = ex.user_id' IN def) > 0 THEN
    def := replace(def, E'    IF ex.code = _code AND ex.direction = _direction AND ex.client_time = _client_time\n'
        || E'       AND EXISTS (SELECT 1 FROM public.employee_cards hc WHERE hc.organization_id = k.organization_id AND hc.card_fp = _fp AND hc.user_id = ex.user_id) THEN\n'
        || E'      RETURN jsonb_build_object(''result'', ''duplicate'', ''punch_id'', ex.id);\n    END IF;\n', '');
    EXECUTE replace(def, 'SELECT x.id, x.kiosk_id, x.user_id, x.code, x.direction, x.client_time INTO ex', 'SELECT x.id, x.kiosk_id INTO ex');
  END IF;
  def := pg_get_functiondef('public.kiosk_correction_insert(uuid,text,text,timestamptz,text)'::regprocedure);
  IF position('pu.client_time = _at' IN def) > 0 THEN
    EXECUTE replace(def, E'  IF EXISTS (SELECT 1 FROM public.punches pu WHERE pu.user_id = _uid AND pu.client_time = _at AND pu.code = _code AND pu.direction = _direction AND pu.voided_at IS NULL) THEN\n'
        || E'    RETURN ''duplicate'';\n  END IF;\n', '');
  END IF;
END
$spat$;
NOTIFY pgrst, 'reload schema';
