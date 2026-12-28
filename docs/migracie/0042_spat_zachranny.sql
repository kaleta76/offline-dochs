-- Návrat migrácie 0042: aj PN zapísaná alebo predĺžená vedúcim čaká na vzatie na vedomie. Opakovateľný, údaje sa nemenia. Netreba ho pred návratom 0040 ani 0039.
DO $spat$
DECLARE z record;
BEGIN
  IF to_regclass('public.absence_requests') IS NULL THEN RETURN; END IF;
  FOR z IN SELECT * FROM (VALUES
    ('public.absence_create(uuid,uuid,uuid,text,date,date,int,text)', 'needs_approval, status, created_by)', 'needs_approval, status, created_by, ack_by, ack_at)'),
    ('public.absence_create(uuid,uuid,uuid,text,date,date,int,text)', 'ty.needs_approval, st, _actor) RETURNING',
     'ty.needs_approval, st, _actor, CASE WHEN st = ''approved'' AND _actor <> _uid THEN _actor END, CASE WHEN st = ''approved'' AND _actor <> _uid THEN now() END) RETURNING'),
    ('public.absence_prolong(uuid,uuid,uuid,date)', 'ack_by = NULL, ack_at = NULL', 'ack_by = CASE WHEN _actor <> _uid THEN _actor END, ack_at = CASE WHEN _actor <> _uid THEN now() END')
  ) v(f, stare, nove) LOOP
    EXECUTE replace(pg_get_functiondef(z.f::regprocedure), z.nove, z.stare);
  END LOOP;
END
$spat$;

NOTIFY pgrst, 'reload schema';
