-- Kontrola PRED migráciou 0035 (len čítanie, nič nemení): sú splnené predpoklady a ako vyzerá platná konfigurácia organizácií, ktorú kiosk po migrácii dostane.
-- Spustenie (vlastný server): docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0035_kontrola_pred.sql
-- Spustenie (dev-linux): docker exec -i supabase_db_nbvsvkwizywoflbhvfzl psql -U supabase_admin -d postgres -X -f - < docs/migracie/0035_kontrola_pred.sql
-- Lovable Cloud: obsah vložte do SQL editora (len SELECT).
-- 1. Predpoklady: všetko má byť „ano“, funkcia kiosk_terminal_config pred migráciou „nie“.
SELECT to_regclass('public.settings_versions') IS NOT NULL AS settings_versions_ano,
       to_regprocedure('public.settings_version_for(uuid,date)') IS NOT NULL AS settings_version_for_ano,
       to_regprocedure('public.settings_month_now()') IS NOT NULL AS settings_month_now_ano,
       to_regclass('public.kiosks') IS NOT NULL AS kiosks_ano,
       to_regprocedure('public.kiosk_by_key(text)') IS NOT NULL AS kiosk_by_key_ano,
       to_regprocedure('public.kiosk_terminal_config(text)') IS NOT NULL AS kiosk_terminal_config_uz_je;
-- 2. Platná verzia pre aktuálny mesiac a počty (len identifikátor organizácie, bez obsahu): z nej kiosk po migrácii odvodí tlačidlá.
SELECT left(o.id::text, 8) AS org, v.ord, v.origin, v.config_version,
       CASE WHEN jsonb_typeof(v.config -> 'interruptions') = 'array' THEN jsonb_array_length(v.config -> 'interruptions') END AS prerusenia,
       CASE WHEN jsonb_typeof(v.config -> 'terminal_code_map') = 'array' THEN jsonb_array_length(v.config -> 'terminal_code_map') END AS riadkov_mapy,
       (SELECT count(*) FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v.config -> 'interruptions') = 'array' THEN v.config -> 'interruptions' ELSE '[]'::jsonb END) e
         WHERE e.value ->> 'terminal_button' = 'true') AS tlacidiel_pre_terminal
  FROM public.organizations o
  LEFT JOIN public.settings_versions v ON v.id = public.settings_version_for(o.id, public.settings_month_now())
 ORDER BY 1;
-- 3. Kiosky (len počet podľa stavu): kiosk s platným kľúčom bude funkciu volať.
SELECT k.status, count(*) AS kioskov FROM public.kiosks k GROUP BY k.status ORDER BY 1;
