-- Migrácia 0025: prehľad kioskov a kariet pre správcu (jedna čítacia funkcia).
-- Súvisí s migráciou 0024 (model kiosku). Karta „Kiosky a karty“ v Správe potrebuje zoznam kioskov, aktívnych kariet a zamestnancov s kiosk PIN-om.
-- Migrácia 0024 na to dala len čítanie vybraných stĺpcov z tabuliek (`select=`), ale firemný proxy (Fortinet so SSL inšpekciou) zatvára GET dopyty
-- `/rest/v1/*?select=…`, preto zoznamy idú cez jednu RPC (POST), rovnako ako get_admin_overview (AGENTS.md: nové čítania po prihlásení sú malé RPC).
--
-- Čo táto migrácia robí:
--   * pridáva jedinú funkciu public.kiosk_admin_overview(), ktorá vráti jsonb
--       {"kiosks":   [{id, label, status, approved_at, last_seen_at, revoked_at}, …]   (aktívne a zrušené kiosky, najviac 50, od najnovšieho),
--        "cards":    [{id, user_id, assigned_at}, …]                                      (len aktívne karty organizácie, najviac 1000),
--        "pin_users":[user_id, …]}                                                         (zamestnanci s nastaveným kiosk PIN-om, najviac 1000)
--
-- Čo sa NEMENÍ: tabuľky, politiky a práva z migrácie 0024, ostatné funkcie kiosku, `punches` a hash reťaz, `contract/`, prenos organizácie
-- (funkcia nič neukladá a nepridáva tabuľku). Funkcia nezapisuje nič, ani do audit_log.
--
-- Bezpečnosť:
--   * SECURITY DEFINER s pevným search_path, vstup nemá. Oprávnenie aj organizáciu určuje kiosk_admin_org() ako pri ostatných správcovských funkciách:
--     bez prihlásenia alebo bez roly správca vyhodí chybu (nie prázdny zoznam), ostatné organizácie nikdy nevidno.
--   * Vracia len tie stĺpce, ktoré správcovi už dnes sprístupňuje 0024 (id, názov, stav, časy; id karty, id zamestnanca a čas priradenia;
--     id zamestnancov s PIN-om). **Nikdy** odtlačok karty (card_fp), odtlačok kľúča zariadenia (device_token_hash), párovací kód, kľúč organizácie
--     na odtlačky ani odtlačok PIN-u. Test to kontroluje (tools/sql_test/0025_testy.sql).
--   * Právo na vykonanie majú len prihlásení (authenticated) a service_role; anon nie.
--
-- Predpoklady: 0024. Opakovateľné (CREATE OR REPLACE). Pred spustením nie je potrebná osobitná záloha (nič sa nemení v údajoch), no po 0024
-- ide o zmenu schémy, takže platí obvyklý postup (docs/ZALOHA-DATABAZY.md). Návrat: 0025_spat_zachranny.sql (zruší funkciu; klient v Správe
-- bez nej číta zoznamy staršou cestou `select=` a všetko ostatné funguje).
-- Spúšťa sa v SQL editore alebo cez psql, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regclass('public.kiosks') IS NULL OR to_regclass('public.employee_cards') IS NULL OR to_regclass('public.kiosk_pins') IS NULL
     OR to_regprocedure('public.kiosk_admin_org()') IS NULL THEN
    RAISE EXCEPTION '0025: chýba migrácia 0024 (model kiosku). Nič sa nezmenilo.';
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
