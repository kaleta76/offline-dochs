-- 0026 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti funkciu public.kiosk_admin_overview() do tvaru z migrácie 0025 (bez poľa `revoked_cards`).
-- Spúšťajte ho len ak migrácia 0026 niečo pokazila. Funkcia ostáva (nová aj stará verzia klienta ju používa), len prestane vracať zrušené karty.
-- ČO SA STRATÍ: nič (funkcia nič neukladá, zrušené karty ostávajú v tabuľke employee_cards). Sekcia „Zrušené karty“ v Správe bude prázdna a skryje sa.
-- Skript je opakovateľný. Predpoklad: migrácia 0025 (funkcia existuje).
DO $predpoklady$
BEGIN
  IF to_regprocedure('public.kiosk_admin_overview()') IS NULL OR to_regclass('public.employee_cards') IS NULL
     OR to_regprocedure('public.kiosk_admin_org()') IS NULL THEN
    RAISE EXCEPTION '0026 SPÄŤ: chýba funkcia kiosk_admin_overview (migrácia 0025). Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION public.kiosk_admin_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org();
BEGIN
  RETURN jsonb_build_object(
    'kiosks', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
               'id', k.id, 'label', k.label, 'status', k.status, 'approved_at', k.approved_at,
               'last_seen_at', k.last_seen_at, 'revoked_at', k.revoked_at)
             ORDER BY k.approved_at DESC NULLS LAST, k.id)
        FROM (SELECT x.id, x.label, x.status, x.approved_at, x.last_seen_at, x.revoked_at
                FROM public.kiosks x
               WHERE x.organization_id = org AND x.status IN ('active', 'revoked')
               ORDER BY x.approved_at DESC NULLS LAST, x.id
               LIMIT 50) k), '[]'::jsonb),
    'cards', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', c.id, 'user_id', c.user_id, 'assigned_at', c.assigned_at)
             ORDER BY c.assigned_at DESC, c.id)
        FROM (SELECT x.id, x.user_id, x.assigned_at
                FROM public.employee_cards x
               WHERE x.organization_id = org AND x.status = 'active'
               ORDER BY x.assigned_at DESC, x.id
               LIMIT 1000) c), '[]'::jsonb),
    'pin_users', COALESCE((
      SELECT jsonb_agg(p.user_id ORDER BY p.user_id)
        FROM (SELECT x.user_id FROM public.kiosk_pins x WHERE x.organization_id = org ORDER BY x.user_id LIMIT 1000) p), '[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION public.kiosk_admin_overview() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_admin_overview() TO authenticated, service_role;
