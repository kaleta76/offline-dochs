-- 0043: počet žiadostí, ktoré čakajú na prihláseného vedúceho alebo zástupcu. Prvá časť upozornenia vedúcemu (návrh kiosku a mobilu z 10. 12. 2026, časť 5).
--
-- Čo pribudne: jedna funkcia public.my_approval_count(). Vráti jediné číslo pre značku pri „Môj tím“; žiadne mená, osobné čísla, druhy ani dni.
-- Počítajú sa: čakajúce opravy, zneplatnenia, neprítomnosti na schválenie, žiadosti o zrušenie neprítomnosti a PN na vedomie.
-- Komu: priamemu vedúcemu a jeho zástupcovi. Správcovi len vtedy, keď pre zamestnanca nie je vedúci ani zástupca, ktorý by vedel rozhodnúť (approvers_unavailable z 0032),
-- aby sa správcovi neukazovali žiadosti, ktoré má vybaviť niekto iný. O tom, kto smie rozhodnúť, sa nič nemení. Nepočítajú sa neoverené razenia ani zariadenia.
--
-- Vplyv: tabuľky, existujúce funkcie, práva, punches, profiles, export, hash reťaz, contract/ ani access/ sa nemenia. Len čítanie, bez auditu.
-- Riziká: prihlásený zistí len počet pre seba; bežný zamestnanec dostane 0.
-- Predpoklady: 0032, 0039. Opakovateľná. PRED SPUSTENÍM: záloha. Poradie voči aplikácii je ľubovoľné (bez funkcie sa značka neukáže). Návrat: 0043_spat_zachranny.sql (pred návratom 0039).
-- Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.
DO $predpoklady$
BEGIN
  IF to_regclass('public.absence_requests') IS NULL OR to_regprocedure('public.approval_basis(uuid)') IS NULL OR to_regprocedure('public.approvers_unavailable(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0043 potrebuje migrácie 0032 a 0039. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION public.my_approval_count() RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  WITH caka AS (
    SELECT x.user_id, count(*) AS n
      FROM (SELECT c.user_id FROM public.corrections c WHERE c.status = 'pending'
            UNION ALL SELECT v.user_id FROM public.punch_void_requests v WHERE v.status = 'pending'
            UNION ALL SELECT a.user_id FROM public.absence_requests a
              WHERE a.status = 'pending' OR a.cancel_from IS NOT NULL OR (a.status = 'approved' AND NOT a.needs_approval AND a.ack_at IS NULL)) x
      JOIN public.profiles p ON p.id = x.user_id AND p.organization_id = public.my_organization()
     GROUP BY x.user_id
  ), smie AS (SELECT c.user_id, c.n, public.approval_basis(c.user_id) AS basis FROM caka c)
  SELECT COALESCE(sum(s.n) FILTER (WHERE s.basis IN ('manager', 'deputy', 'admin_fallback') OR (s.basis = 'admin' AND public.approvers_unavailable(s.user_id))), 0)::integer
    FROM smie s
$$;

REVOKE ALL ON FUNCTION public.my_approval_count() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.my_approval_count() TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
