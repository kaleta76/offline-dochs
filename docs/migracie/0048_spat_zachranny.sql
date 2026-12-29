-- Návrat migrácie 0048 (príkazy na nadčas v aplikácii). Opakovateľný.
-- Zmaže príkazy zadané v aplikácii; otvorené mesiace sa potom počítajú, akoby príkazy neboli, uzavreté sa nemenia. Tlačidlo Nadčas v nastaveniach ostane.
-- Najprv vráťte aplikáciu, potom databázu; návrat 0047 je možný až po tomto návrate. PRED SPUSTENÍM: záloha; neprebieha export organizácie.
DO $predpoklady$
BEGIN
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a návrat spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

DO $spat$
DECLARE def text;
BEGIN
  def := pg_get_functiondef('public.settings_for_month(date,uuid)'::regprocedure);
  EXECUTE replace(def, '''app_orders'', public.app_overtime_days(_user, m), ', '');
  def := pg_get_functiondef('public.kiosk_month_settings(uuid,uuid,date)'::regprocedure);
  EXECUTE replace(def, '''app_orders'', public.app_overtime_days(_uid, m), ', '');
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  EXECUTE replace(def, ',(41, ''public.overtime_orders'', NULL, ''organization_id = $1'', ''created_at, id'', ''rows'', ''{}'', ''{}'') ', '');
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  EXECUTE replace(def, ', (''public.overtime_orders'', ''id'', ''own''), (''public.overtime_orders'', ''organization_id'', ''org''), (''public.overtime_orders'', ''user_id'', ''owner''), (''public.overtime_orders'', ''created_by'', ''user_loose''), (''public.overtime_orders'', ''cancelled_by'', ''user_loose'')', '');
END
$spat$;

DROP FUNCTION IF EXISTS public.overtime_button_add(date), public.overtime_orders_list(date), public.overtime_order_cancel(uuid), public.overtime_order_create(uuid, date, date, text), public.overtime_button_present(jsonb),
  public.app_overtime_days(uuid, date), public.app_orders_month(uuid, date);
DROP TABLE IF EXISTS public.overtime_orders;

NOTIFY pgrst, 'reload schema';
