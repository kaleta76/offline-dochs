-- 0051: upozornenie mailom na zlyhanú zálohu servera. Rozhodnuté 30. 12. 2026.
--
-- Čo pribudne (nič existujúce sa nemení):
--   * schéma dochs_server mimo API: alerts (adresa správcu na organizáciu, žiadosť o skúšobný mail, posledné odoslanie) a state (posledná kontrola zálohy). Klient k nim nemá prístup.
--   * server_alert_get(), server_alert_set(_email), server_alert_test(): len správca vlastnej organizácie.
-- Mail neposiela databáza ani aplikácia, ale skript servera tools/server/upozornenia.sh; heslo k pošte je len v súbore na serveri. Text mailu neobsahuje osobné údaje.
-- Adresu vidí len správca organizácie, do auditu sa nezapisuje. Patrí serveru, prenos organizácie na iný server ju nenesie.
-- Predpoklady: 0002. Opakovateľná. PRED SPUSTENÍM: záloha. Návrat: 0051_spat_zachranny.sql. Na Lovable nemá zmysel, tam skript nebeží.
DO $predpoklady$
BEGIN
  IF to_regprocedure('public.my_organization()') IS NULL OR to_regprocedure('public.has_role(uuid,public.app_role)') IS NULL OR to_regclass('public.audit_log') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0051 potrebuje migráciu 0002. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE SCHEMA IF NOT EXISTS dochs_server;
REVOKE ALL ON SCHEMA dochs_server FROM PUBLIC, anon, authenticated;
CREATE TABLE IF NOT EXISTS dochs_server.alerts (
  organization_id uuid PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  email text NOT NULL CHECK (length(email) <= 200 AND email ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$'),
  test_at timestamptz, sent_at timestamptz, failed_at timestamptz);
CREATE TABLE IF NOT EXISTS dochs_server.state (
  one boolean PRIMARY KEY DEFAULT true CHECK (one),
  checked_at timestamptz NOT NULL, backup_at timestamptz,
  problem text CHECK (problem IN ('zlyhala', 'stara', 'ziadna', 'nezapnuta', 'disk')));
REVOKE ALL ON dochs_server.alerts, dochs_server.state FROM PUBLIC, anon, authenticated;
ALTER TABLE dochs_server.alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE dochs_server.state ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.server_alert_get() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.my_organization(); a dochs_server.alerts; s dochs_server.state;
BEGIN
  IF auth.uid() IS NULL OR org IS NULL OR NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  SELECT * INTO a FROM dochs_server.alerts x WHERE x.organization_id = org;
  SELECT * INTO s FROM dochs_server.state;
  RETURN jsonb_build_object('email', a.email, 'test_waiting', a.test_at IS NOT NULL, 'sent_at', a.sent_at, 'failed_at', a.failed_at,
    'checked_at', s.checked_at, 'backup_at', s.backup_at, 'problem', s.problem);
END $$;

-- Prázdna adresa upozornenia vypne.
CREATE OR REPLACE FUNCTION public.server_alert_set(_email text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.my_organization(); e text := NULLIF(btrim(_email), '');
BEGIN
  IF auth.uid() IS NULL OR org IS NULL OR NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  IF e IS NULL THEN DELETE FROM dochs_server.alerts x WHERE x.organization_id = org;
  ELSE
    IF length(e) > 200 OR e !~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$' THEN RAISE EXCEPTION 'Neplatná e-mailová adresa'; END IF;
    INSERT INTO dochs_server.alerts (organization_id, email) VALUES (org, e)
    ON CONFLICT (organization_id) DO UPDATE SET email = excluded.email, test_at = NULL, sent_at = NULL, failed_at = NULL WHERE dochs_server.alerts.email <> excluded.email;
  END IF;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), CASE WHEN e IS NULL THEN 'server.alert_off' ELSE 'server.alert_on' END, org::text, '{}'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.server_alert_test() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.my_organization();
BEGIN
  IF auth.uid() IS NULL OR org IS NULL OR NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  IF EXISTS (SELECT 1 FROM dochs_server.alerts x WHERE x.organization_id = org AND x.sent_at > now() - interval '5 minutes') THEN RAISE EXCEPTION 'Mail odišiel pred chvíľou, ďalší skúste o 5 minút'; END IF;
  UPDATE dochs_server.alerts x SET test_at = now(), failed_at = NULL WHERE x.organization_id = org;
  IF NOT FOUND THEN RAISE EXCEPTION 'Najprv uložte adresu'; END IF;
END $$;

REVOKE ALL ON FUNCTION public.server_alert_get(), public.server_alert_set(text), public.server_alert_test() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.server_alert_get(), public.server_alert_set(text), public.server_alert_test() TO authenticated, service_role;
NOTIFY pgrst, 'reload schema';
-- Kontrola po spustení: docs/migracie/0051_kontrola_po.sql (všade t).
