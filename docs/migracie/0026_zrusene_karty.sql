-- Migrácia 0026: zrušené karty v prehľade kioskov a kariet pre správcu (rozšírenie funkcie z 0025).
-- Súvisí s migráciami 0024 (model kiosku) a 0025 (kiosk_admin_overview). Karta „Kiosky a karty“ v Správe doteraz ukazovala len aktívne karty;
-- zrušená karta v tabuľke ostáva (revoked_at), no správca ju nemal kde vidieť. Táto migrácia pridá do odpovede funkcie piate pole `revoked_cards`.
--
-- Čo táto migrácia robí:
--   * nahrádza (CREATE OR REPLACE) jedinú funkciu public.kiosk_admin_overview(): vráti jsonb s doterajšími poľami
--       {"kiosks":   [... bez zmeny ...],
--        "cards":    [{id, user_id, assigned_at}, … bez zmeny, len aktívne],
--        "revoked_cards": [{id, user_id, assigned_at, revoked_at}, …]   (zrušené karty organizácie, od naposledy zrušenej, najviac 100),
--        "pin_users":[... bez zmeny ...]}
--   * podpis funkcie, jej práva (EXECUTE len authenticated a service_role) a bezpečnostné vlastnosti ostávajú rovnaké ako v 0025.
--
-- Čo sa NEMENÍ: tabuľky, politiky a práva z migrácie 0024, ostatné funkcie kiosku, `punches` a hash reťaz, `contract/`, prenos organizácie
-- (funkcia nič neukladá a nepridáva tabuľku). Funkcia nezapisuje nič, ani do audit_log.
--
-- Bezpečnosť:
--   * Zrušené karty vidí len správca vlastnej organizácie (kiosk_admin_org() ako doteraz). Vracia len id karty, id zamestnanca, čas priradenia
--     a čas zrušenia. **Nikdy** odtlačok karty (card_fp), kľúče ani kódy. Test to kontroluje (tools/sql_test/0026_testy.sql).
--   * Starý klient (bez sekcie Zrušené karty) nové pole ignoruje; nový klient funguje aj so staršou funkciou z 0025 (pole chýba = prázdny zoznam).
--
-- Predpoklady: 0025. Opakovateľné (CREATE OR REPLACE). Údaje sa nemenia, no ide o zmenu schémy, takže platí obvyklý postup
-- (docs/ZALOHA-DATABAZY.md). Návrat: 0026_spat_zachranny.sql (vráti funkciu do tvaru z 0025; nič sa nestratí).
-- Spúšťa sa v SQL editore alebo cez psql, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regprocedure('public.kiosk_admin_overview()') IS NULL OR to_regclass('public.employee_cards') IS NULL
     OR to_regprocedure('public.kiosk_admin_org()') IS NULL THEN
    RAISE EXCEPTION '0026: chýba migrácia 0025 (kiosk_admin_overview). Nič sa nezmenilo.';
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
    'revoked_cards', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', r.id, 'user_id', r.user_id, 'assigned_at', r.assigned_at, 'revoked_at', r.revoked_at)
             ORDER BY r.revoked_at DESC, r.id)
        FROM (SELECT x.id, x.user_id, x.assigned_at, x.revoked_at
                FROM public.employee_cards x
               WHERE x.organization_id = org AND x.status = 'revoked'
               ORDER BY x.revoked_at DESC, x.id
               LIMIT 100) r), '[]'::jsonb),
    'pin_users', COALESCE((
      SELECT jsonb_agg(p.user_id ORDER BY p.user_id)
        FROM (SELECT x.user_id FROM public.kiosk_pins x WHERE x.organization_id = org ORDER BY x.user_id LIMIT 1000) p), '[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION public.kiosk_admin_overview() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_admin_overview() TO authenticated, service_role;
