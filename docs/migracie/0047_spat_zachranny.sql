-- Návrat migrácie 0047 (dávky s HR). Opakovateľný.
-- Zmaže evidenciu dávok, potvrdení a počty čakajúcich razení z kioskov. Razenia ani údaje prijaté z HR sa nemenia. Po opätovnej migrácii začne číslovanie odznova
-- a HR to spozná ako nový server (treba potvrdiť). Najprv vráťte aplikáciu, potom databázu; návrat 0046 je možný až po tomto návrate.
-- PRED SPUSTENÍM: záloha; neprebieha export organizácie.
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
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  EXECUTE replace(def, ',(39, ''public.hr_streams'', NULL, ''organization_id = $1'', ''stream'', ''rows'', ''{}'', ''{}''),(40, ''public.hr_batches'', NULL, ''organization_id = $1'', ''stream, direction, id'', ''rows'', ''{}'', ''{}'') ', '');
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  EXECUTE replace(def, ', (''public.hr_streams'', ''organization_id'', ''org''), (''public.hr_streams'', ''generation'', ''own''), (''public.hr_batches'', ''organization_id'', ''org''), (''public.hr_batches'', ''id'', ''own''), (''public.hr_batches'', ''generation'', ''own''), (''public.hr_batches'', ''stream'', ''own''), (''public.hr_batches'', ''created_by'', ''user_loose'')', '');
END
$spat$;

DROP FUNCTION IF EXISTS public.hr_transfer_overview(), public.hr_batch_confirm(uuid, text), public.hr_batch_reject(jsonb, text, text), public.hr_batch_accept(jsonb, text, jsonb, jsonb, boolean, date, boolean),
  public.hr_receipt_prepare(text), public.hr_batch_download(uuid), public.hr_batch_store(uuid, text, text), public.hr_batch_prepare(text), public.hr_transfer_new_generation(text, boolean), public.hr_transfer_set(boolean, date, text),
  public.hr_pending_receipts(uuid, text), public.hr_head_check(jsonb, text, uuid), public.hr_receipt_code(uuid, text, text), public.hr_utc(timestamptz), public.kiosk_queue_report(text, int);
-- funkcie s typom riadku tabuľky zmiznú s ňou
DROP FUNCTION IF EXISTS public.hr_stream_lock(uuid, text);
DROP TABLE IF EXISTS public.hr_batches CASCADE;
DROP TABLE IF EXISTS public.hr_streams CASCADE;
ALTER TABLE public.kiosks DROP COLUMN IF EXISTS waiting, DROP COLUMN IF EXISTS waiting_at;

NOTIFY pgrst, 'reload schema';
