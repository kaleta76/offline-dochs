-- Skúšobná organizačná štruktúra pre skúšky na kiosku a schvaľovania (migrácia 0032): pridá skúšobných zamestnancov s vymyslenými osobnými číslami
-- (rad 9000011 až 9000041), nastaví vedúcich, rolu manažér a zástupcov vedúcich. Správca organizácie ostáva, ako je; nikoho iného skript nemení ani nemaže.
--
-- Spúšťa majiteľka na serveri (dev-linux alebo vlastný server), v databáze organizácie, ktorá je označená ako testovacia (inú skript odmietne).
-- Predvolene je to SKÚŠKA: všetko sa urobí, vypíše sa výsledok a na konci sa zmeny zahodia (ROLLBACK). Na zápis treba -v zapis=1.
--
--   docker exec -i $DB psql -U supabase_admin -d postgres -X -v ON_ERROR_STOP=1 -v org=PREDPONA_ID_ORGANIZACIE -f - < skusobna-struktura.sql
--   (na zápis pridaj  -v zapis=1 ;  $DB je dev-linux  supabase_db_nbvsvkwizywoflbhvfzl  alebo vlastný server  supabase-db)
--
-- Premenné (-v meno=hodnota):
--   org            povinná: aspoň prvých 8 znakov ID organizácie (kód organizácie v aplikácii je jeho začiatok, napr. d872faf2)
--   zapis          0 (predvolené) = skúška bez zápisu, 1 = zapísať
--   vytvor         1 (predvolené) = chýbajúce účty vytvoriť; 0 = nič nevytvárať, len nastaviť štruktúru účtom s číslami zo zoznamu, ktoré už existujú
--                  (napr. založeným v Správe → Prístup zamestnancov; v tomto režime sa existujúce účty preberajú vždy)
--   prevziat       0 (predvolené) = ak už existuje účet s číslom zo zoznamu, ktorý skript nevytvoril, skončí chybou; 1 = taký účet prevziať a nastaviť
--   druhy_spravca  0 (predvolené) = bez druhého správcu; 1 = pridať aj účet s rolou správca (na skúšku „správca nie vlastné“)
--   spravca        voliteľná: predpona ID správcu, ktorého konaním sa nastavuje štruktúra (ak organizácia nemá práve jedného pôvodného správcu)
--
-- Čo skript robí:
--  * účty: vytvorí ich tak ako Správa → Prístup zamestnancov pre „len kiosk“ (prihlasovací účet s náhodným heslom, ktoré nikto nepozná; účet je „čaká na PIN“,
--    žiadny PIN do aplikácie nevzniká). Vedúcim, zástupcom a druhému správcovi vydaj PIN v Správe → Prístup zamestnancov („Vydať PIN“), ak sa majú prihlasovať do aplikácie.
--    Kartu a PIN na kiosku (kód od správcu) nastavíš v paneli kioskov ako doteraz. Skript nevytvára ani nevypisuje žiadne PIN-y, kódy, heslá ani karty.
--  * štruktúra: vedúci, oddelenie, role a zástupcov nastavuje ako správca organizácie (rovnaké pravidlá a audit ako z aplikácie; zástupcov cez set_deputy, ak je migrácia 0032).
--  * opakovateľný: druhé spustenie nič nezdvojí, len dorovná štruktúru účtov, ktoré skript vytvoril (majú značku skusobna_struktura v app_metadata).
--  * nemení a nepoužíva žiadne iné účty, nič nemaže ani nedeaktivuje.
--
-- Zoznam účtov je v tabuľke skus_plan nižšie: upraviť ho môžeš, čísla musia byť v rade 9000000 až 9000099 (iné skript odmietne).

\set ON_ERROR_STOP on
\if :{?org}
\else
  DO $$ BEGIN RAISE EXCEPTION 'Chýba -v org=PREDPONA_ID_ORGANIZACIE (aspoň 8 znakov, napr. -v org=d872faf2)'; END $$;
\endif
\if :{?zapis}
\else
  \set zapis 0
\endif
\if :{?vytvor}
\else
  \set vytvor 1
\endif
\if :{?prevziat}
\else
  \set prevziat 0
\endif
\if :{?druhy_spravca}
\else
  \set druhy_spravca 0
\endif
\if :{?spravca}
\else
  \set spravca ''
\endif

BEGIN;
SELECT set_config('dochs.org', :'org', true) AS a, set_config('dochs.vytvor', :'vytvor', true) AS b, set_config('dochs.prevziat', :'prevziat', true) AS c,
       set_config('dochs.druhy_spravca', :'druhy_spravca', true) AS d, set_config('dochs.spravca', :'spravca', true) AS e \gset ignore_

-- Skúšobná štruktúra. Budova A: vedúci VED1 so zástupcom ZAS1 (zástupca mimo tímu) a tromi zamestnancami. Budova B: vedúci VED2 so zástupcom B1,
-- ktorý je zároveň členom jeho tímu. S1 nemá vedúceho (pri prísnom schvaľovaní ho schváli správca ako záloha). SPR2 je voliteľný druhý správca.
CREATE TEMP TABLE skus_plan (
  sap_id     text PRIMARY KEY CHECK (sap_id ~ '^90000[0-9]{2}$'),
  znacka     text NOT NULL,
  oddelenie  text,
  veduci     text,            -- osobné číslo priameho vedúceho
  manazer    boolean NOT NULL DEFAULT false,
  zastupca   text,            -- osobné číslo zástupcu (len pri vedúcom)
  spravca    boolean NOT NULL DEFAULT false,
  volitelny  boolean NOT NULL DEFAULT false,
  stav       text
) ON COMMIT DROP;
INSERT INTO skus_plan (sap_id, znacka, oddelenie, veduci, manazer, zastupca, spravca, volitelny) VALUES
  ('9000011', 'VED1', 'Budova A', NULL,      true,  '9000012', false, false),
  ('9000012', 'ZAS1', 'Budova A', NULL,      false, NULL,      false, false),
  ('9000013', 'A1',   'Budova A', '9000011', false, NULL,      false, false),
  ('9000014', 'A2',   'Budova A', '9000011', false, NULL,      false, false),
  ('9000015', 'A3',   'Budova A', '9000011', false, NULL,      false, false),
  ('9000021', 'VED2', 'Budova B', NULL,      true,  '9000022', false, false),
  ('9000022', 'B1',   'Budova B', '9000021', false, NULL,      false, false),
  ('9000023', 'B2',   'Budova B', '9000021', false, NULL,      false, false),
  ('9000031', 'S1',   NULL,       NULL,      false, NULL,      false, false),
  ('9000041', 'SPR2', NULL,       NULL,      false, NULL,      true,  true);
-- Bez druhého správcu sa jeho riadok nepoužije.
DELETE FROM skus_plan WHERE volitelny AND current_setting('dochs.druhy_spravca') NOT IN ('1', 'on', 'true');

-- 1. Kontroly a vytvorenie chýbajúcich účtov (beží ako správca databázy)
DO $$
DECLARE
  v_prefix   text := lower(btrim(current_setting('dochs.org')));
  v_org      uuid;
  v_name     text;
  v_test     boolean;
  v_adm      uuid;
  v_invite   text;
  v_vytvor   boolean := current_setting('dochs.vytvor') IN ('1', 'on', 'true');
  -- bez vytvárania účtov (vytvor=0) sú cieľom práve účty založené ručne, preto sa preberajú vždy
  v_prevziat boolean := current_setting('dochs.prevziat') IN ('1', 'on', 'true') OR current_setting('dochs.vytvor') NOT IN ('1', 'on', 'true');
  v_id       uuid;
  v_marker   text;
  v_json     jsonb;
  v_cols     text;
  v_conf     text[] := '{}';
  v_pocet    int;
  r          record;
BEGIN
  IF v_prefix !~ '^[0-9a-f-]{8,36}$' THEN RAISE EXCEPTION 'Predpona organizácie musí mať 8 až 36 znakov (číslice a písmená a až f)'; END IF;
  SELECT count(*) INTO v_pocet FROM public.organizations o WHERE o.id::text LIKE v_prefix || '%';
  IF v_pocet <> 1 THEN RAISE EXCEPTION 'Predpone % zodpovedá % organizácií (má byť presne jedna)', v_prefix, v_pocet; END IF;
  SELECT o.id, o.name, o.is_test INTO v_org, v_name, v_test FROM public.organizations o WHERE o.id::text LIKE v_prefix || '%';
  IF NOT v_test THEN RAISE EXCEPTION 'Organizácia nie je označená ako testovacia: skript pracuje len v testovacej organizácii'; END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.organization_id = v_org AND t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export): dokončite alebo zrušte ho a skúste znova';
  END IF;

  -- správca, ktorého konaním sa štruktúra nastavuje: zadaný, inak jediný pôvodný správca organizácie (nie účet vytvorený týmto skriptom)
  IF btrim(current_setting('dochs.spravca')) <> '' THEN
    SELECT count(*) INTO v_pocet FROM public.profiles p JOIN public.user_roles ur ON ur.user_id = p.id AND ur.role = 'admin'
     WHERE p.organization_id = v_org AND p.id::text LIKE lower(btrim(current_setting('dochs.spravca'))) || '%';
    IF v_pocet <> 1 THEN RAISE EXCEPTION 'Predpone správcu zodpovedá % správcov v organizácii (má byť presne jeden)', v_pocet; END IF;
    SELECT p.id INTO v_adm FROM public.profiles p JOIN public.user_roles ur ON ur.user_id = p.id AND ur.role = 'admin'
     WHERE p.organization_id = v_org AND p.id::text LIKE lower(btrim(current_setting('dochs.spravca'))) || '%';
  ELSE
    SELECT count(*) INTO v_pocet FROM public.profiles p JOIN public.user_roles ur ON ur.user_id = p.id AND ur.role = 'admin'
      JOIN auth.users u ON u.id = p.id
     WHERE p.organization_id = v_org AND coalesce(u.raw_app_meta_data ->> 'skusobna_struktura', '') <> '1';
    IF v_pocet <> 1 THEN RAISE EXCEPTION 'Organizácia má % pôvodných správcov; uveď -v spravca=PREDPONA_ID jedného z nich', v_pocet; END IF;
    SELECT p.id INTO v_adm FROM public.profiles p JOIN public.user_roles ur ON ur.user_id = p.id AND ur.role = 'admin'
      JOIN auth.users u ON u.id = p.id
     WHERE p.organization_id = v_org AND coalesce(u.raw_app_meta_data ->> 'skusobna_struktura', '') <> '1';
  END IF;
  PERFORM set_config('dochs.adm', v_adm::text, true);
  PERFORM set_config('dochs.org_id', v_org::text, true);

  -- zoznam: existujúce účty (cudzí účet s číslom zo zoznamu = konflikt, kým sa výslovne neprevezme)
  FOR r IN SELECT * FROM skus_plan ORDER BY sap_id LOOP
    SELECT p.id, coalesce(u.raw_app_meta_data ->> 'skusobna_struktura', '') INTO v_id, v_marker
      FROM public.profiles p LEFT JOIN auth.users u ON u.id = p.id WHERE p.organization_id = v_org AND p.sap_id = r.sap_id;
    IF v_id IS NULL THEN
      UPDATE skus_plan SET stav = CASE WHEN v_vytvor THEN 'nový' ELSE 'chýba' END WHERE sap_id = r.sap_id;
    ELSIF v_marker = '1' THEN
      UPDATE skus_plan SET stav = 'existuje (skript)' WHERE sap_id = r.sap_id;
    ELSIF v_prevziat THEN
      UPDATE skus_plan SET stav = 'prevzatý' WHERE sap_id = r.sap_id;
    ELSE
      v_conf := v_conf || r.sap_id;
    END IF;
  END LOOP;
  IF cardinality(v_conf) > 0 THEN
    RAISE EXCEPTION 'V organizácii už existujú účty s číslami % (nevytvoril ich tento skript). Nič sa nezmenilo. Prevezmi ich (-v prevziat=1) alebo uprav zoznam skus_plan.', array_to_string(v_conf, ', ');
  END IF;

  -- vytvorenie chýbajúcich účtov: rovnaký tvar ako pri Správa → Prístup zamestnancov (len kiosk), cez trigger handle_new_user vznikne profil a rola zamestnanec
  IF v_vytvor THEN
    SELECT code INTO v_invite FROM public.organization_invites WHERE organization_id = v_org;
    IF v_invite IS NULL THEN RAISE EXCEPTION 'Organizácia nemá pozývací kód'; END IF;
    FOR r IN SELECT * FROM skus_plan WHERE stav = 'nový' ORDER BY sap_id LOOP
      v_id := gen_random_uuid();
      v_json := jsonb_build_object(
        'instance_id', '00000000-0000-0000-0000-000000000000', 'id', v_id, 'aud', 'authenticated', 'role', 'authenticated',
        'email', r.sap_id || '.' || v_org || '@accounts.invalid',
        'encrypted_password', CASE WHEN to_regprocedure('extensions.crypt(text,text)') IS NOT NULL
                                   THEN extensions.crypt(gen_random_uuid()::text || gen_random_uuid()::text, extensions.gen_salt('bf')) ELSE '' END,
        'email_confirmed_at', now(), 'created_at', now(), 'updated_at', now(),
        'raw_app_meta_data', jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email'), 'onboarding_pending', true, 'skusobna_struktura', '1'),
        'raw_user_meta_data', jsonb_build_object('invite_code', v_invite, 'sap_id', r.sap_id),
        'is_sso_user', false, 'is_anonymous', false,
        -- GoTrue nezvláda NULL v týchto stĺpcoch (Scan error), preto prázdny text
        'confirmation_token', '', 'recovery_token', '', 'email_change_token_new', '', 'email_change', '', 'email_change_token_current', '',
        'phone_change', '', 'phone_change_token', '', 'reauthentication_token', '');
      SELECT string_agg(quote_ident(c.column_name), ', ' ORDER BY c.ordinal_position) INTO v_cols FROM information_schema.columns c
       WHERE c.table_schema = 'auth' AND c.table_name = 'users' AND c.is_generated = 'NEVER' AND v_json ? c.column_name;
      EXECUTE format('INSERT INTO auth.users (%1$s) SELECT %1$s FROM jsonb_populate_record(NULL::auth.users, $1)', v_cols) USING v_json;
      -- identita „email“ ako ju zakladá správcovské API (len ak tabuľka existuje)
      IF to_regclass('auth.identities') IS NOT NULL THEN
        v_json := jsonb_build_object('id', gen_random_uuid(), 'user_id', v_id, 'provider_id', v_id::text, 'provider', 'email',
          'identity_data', jsonb_build_object('sub', v_id::text, 'email', r.sap_id || '.' || v_org || '@accounts.invalid', 'email_verified', true, 'phone_verified', false),
          'last_sign_in_at', now(), 'created_at', now(), 'updated_at', now());
        SELECT string_agg(quote_ident(c.column_name), ', ' ORDER BY c.ordinal_position) INTO v_cols FROM information_schema.columns c
         WHERE c.table_schema = 'auth' AND c.table_name = 'identities' AND c.is_generated = 'NEVER' AND v_json ? c.column_name;
        EXECUTE format('INSERT INTO auth.identities (%1$s) SELECT %1$s FROM jsonb_populate_record(NULL::auth.identities, $1)', v_cols) USING v_json;
      END IF;
      IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = v_id AND p.organization_id = v_org AND p.sap_id = r.sap_id) THEN
        RAISE EXCEPTION 'Účet sa nevytvoril správne (profil nevznikol): nič sa nezapíše';
      END IF;
      -- audit ako pri „Vydať PIN“ v Správe (len identifikátor, žiadne PIN-y ani kódy)
      INSERT INTO public.audit_log (actor, action, target, details) VALUES (v_adm, 'employee_provisioned', v_id::text, jsonb_build_object('zdroj', 'skusobna_struktura'));
    END LOOP;
  END IF;
END $$;

-- 2. Štruktúra: beží ako správca organizácie (rovnaké pravidlá, oprávnenia a audit ako pri nastavovaní v Správe)
DO $$
DECLARE
  v_adm  uuid := current_setting('dochs.adm')::uuid;
  v_org  uuid := current_setting('dochs.org_id')::uuid;
  -- zoznam sa načíta ešte pred prepnutím roly (dočasná tabuľka patrí správcovi databázy)
  v_plan jsonb := (SELECT jsonb_agg(to_jsonb(p) ORDER BY p.sap_id) FROM skus_plan p);
  v_ved  uuid;
  v_zas  uuid;
  r      record;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', v_adm::text, true);
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;

  -- oddelenie, priamy vedúci a roly
  FOR r IN SELECT x.*, pr.id AS uid
             FROM jsonb_to_recordset(v_plan) AS x(sap_id text, oddelenie text, veduci text, manazer boolean, zastupca text, spravca boolean)
             JOIN public.profiles pr ON pr.organization_id = v_org AND pr.sap_id = x.sap_id ORDER BY x.sap_id LOOP
    SELECT pv.id INTO v_ved FROM public.profiles pv WHERE pv.organization_id = v_org AND pv.sap_id = r.veduci;
    IF r.veduci IS NOT NULL AND v_ved IS NULL THEN RAISE EXCEPTION 'Vedúci % pre účet % nie je v organizácii (použi vytvor=1 alebo ho založ)', r.veduci, r.sap_id; END IF;
    UPDATE public.profiles SET department = r.oddelenie, manager_id = v_ved
     WHERE id = r.uid AND (department IS DISTINCT FROM r.oddelenie OR manager_id IS DISTINCT FROM v_ved);
    IF r.manazer THEN INSERT INTO public.user_roles (user_id, role) VALUES (r.uid, 'manager') ON CONFLICT (user_id, role) DO NOTHING; END IF;
    IF r.spravca THEN INSERT INTO public.user_roles (user_id, role) VALUES (r.uid, 'admin') ON CONFLICT (user_id, role) DO NOTHING; END IF;
  END LOOP;

  -- zástupcovia vedúcich (len ak je v databáze migrácia 0032)
  IF to_regprocedure('public.set_deputy(uuid,uuid)') IS NULL THEN
    RAISE NOTICE 'Migrácia 0032 nie je v databáze: zástupcovia sa nenastavili.';
  ELSE
    FOR r IN SELECT x.*, pr.id AS uid
               FROM jsonb_to_recordset(v_plan) AS x(sap_id text, manazer boolean, zastupca text)
               JOIN public.profiles pr ON pr.organization_id = v_org AND pr.sap_id = x.sap_id WHERE x.manazer AND x.zastupca IS NOT NULL ORDER BY x.sap_id LOOP
      SELECT pz.id INTO v_zas FROM public.profiles pz WHERE pz.organization_id = v_org AND pz.sap_id = r.zastupca;
      IF v_zas IS NULL THEN RAISE EXCEPTION 'Zástupca % pre vedúceho % nie je v organizácii', r.zastupca, r.sap_id; END IF;
      PERFORM public.set_deputy(r.uid, v_zas);
    END LOOP;
  END IF;
  RESET ROLE;
END $$;

-- 3. Výsledok (osobné čísla sú vymyslené; žiadne PIN-y ani kódy sa nevypisujú)
\echo
\echo '== Výsledok (stav v databáze po úpravách) =='
SELECT p.sap_id AS cislo, p.znacka, p.stav, p.oddelenie,
       (SELECT string_agg(ur.role::text, ',' ORDER BY ur.role::text) FROM public.user_roles ur WHERE ur.user_id = pr.id) AS roly,
       (SELECT m.sap_id FROM public.profiles m WHERE m.id = pr.manager_id) AS veduci,
       (SELECT d.sap_id FROM public.profiles d WHERE d.id::text = to_jsonb(pr) ->> 'deputy_id') AS zastupca
  FROM skus_plan p LEFT JOIN public.profiles pr ON pr.organization_id = current_setting('dochs.org_id')::uuid AND pr.sap_id = p.sap_id
 ORDER BY p.sap_id;
SELECT o.name AS organizacia, (SELECT count(*) FROM public.profiles x WHERE x.organization_id = o.id) AS ucty_spolu,
       (SELECT count(*) FROM skus_plan WHERE stav = 'nový') AS novych
  FROM public.organizations o WHERE o.id = current_setting('dochs.org_id')::uuid;

\if :zapis
  \echo 'ZAPÍSANÉ (COMMIT).'
  COMMIT;
\else
  \echo 'SKÚŠKA: nič sa nezapísalo (ROLLBACK). Na zápis spusti znova s -v zapis=1.'
  ROLLBACK;
\endif
