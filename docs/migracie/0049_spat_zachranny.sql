-- Návrat migrácie 0049 (šifrovanie dávok). Opakovateľný.
-- Zmaže verejné kľúče HR a vypne šifrovanie: aplikácia potom prijme aj nešifrovanú dávku. HR Access so zapnutým šifrovaním nešifrovanú odmietne, treba ho vypnúť aj tam.
-- Najprv vráťte aplikáciu, potom databázu; návrat 0048 je možný až po tomto návrate. PRED SPUSTENÍM: záloha; neprebieha export organizácie.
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
  def := pg_get_functiondef('public.hr_transfer_overview()'::regprocedure);
  def := replace(def, '''encrypted'', s.encrypted, ''keys'', (SELECT COALESCE(jsonb_agg(jsonb_build_object(''sign_id'', k.sign_id, ''enc_id'', k.enc_id, ''sign_key'', k.sign_key, ''enc_key'', k.enc_key, ''fingerprint'', public.hr_key_fingerprint(org, ''HR'', k.stream, k.sign_key, k.enc_key), ''added_at'', k.added_at, ''revoked_at'', k.revoked_at) ORDER BY k.added_at, k.sign_id), ''[]''::jsonb) FROM public.hr_peer_keys k WHERE k.organization_id = org AND k.stream = s.stream), ', '');
  EXECUTE replace(def, 'RETURN jsonb_build_object(''organization_id'', org, ', 'RETURN jsonb_build_object(');
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  EXECUTE replace(def, ',(42, ''public.hr_peer_keys'', NULL, ''organization_id = $1'', ''stream, sign_id'', ''rows'', ''{}'', ''{}'') ', '');
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  EXECUTE replace(def, ', (''public.hr_peer_keys'', ''organization_id'', ''org''), (''public.hr_peer_keys'', ''stream'', ''own''), (''public.hr_peer_keys'', ''added_by'', ''user_loose''), (''public.hr_peer_keys'', ''revoked_by'', ''user_loose'')', '');
END
$spat$;

DROP FUNCTION IF EXISTS public.hr_key_add(text, text, text), public.hr_key_revoke(text, text), public.hr_encryption_set(text, boolean), public.hr_key_fingerprint(uuid, text, text, text, text);
DROP TABLE IF EXISTS public.hr_peer_keys;
ALTER TABLE public.hr_streams DROP COLUMN IF EXISTS encrypted;

NOTIFY pgrst, 'reload schema';
