-- Testy migrácie 0031 (kiosk: Môj mesiac a žiadosti zamestnanca); spúšťa sa až po nej (tools/sql_test/0031.sh).
-- Zlyhanie ukončí test chybou "TEST ZLYHAL". Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A4 'a4000000-0000-4000-8000-000000000004'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set B2 'b2000000-0000-4000-8000-000000000002'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set KB '3333333333333333333333333333333333333333333333333333333333333333'
\set V1 '11000000-0000-4000-8000-000000000001'
\set V2 '11000000-0000-4000-8000-000000000002'
SELECT max(v) FILTER (WHERE k = 'm_cur') AS m_cur, max(v) FILTER (WHERE k = 'm_prev') AS m_prev, max(v) FILTER (WHERE k = 'm_old') AS m_old, max(v) FILTER (WHERE k = 'm_next') AS m_next,
       max(v) FILTER (WHERE k = 'org_a') AS org_a, max(v) FILTER (WHERE k = 'org_b') AS org_b, max(v) FILTER (WHERE k = 'pid_a2') AS pid_a2, max(v) FILTER (WHERE k = 'pid_a3') AS pid_a3,
       max(v) FILTER (WHERE k = 'pid_a6_2d') AS pid_a6_2d, max(v) FILTER (WHERE k = 'pid_a6_3d') AS pid_a6_3d, max(v) FILTER (WHERE k = 'pid_a6_4d') AS pid_a6_4d,
       max(v) FILTER (WHERE k = 'pid_a6_20d') AS pid_a6_20d, max(v) FILTER (WHERE k = 'pid_a10_free') AS pid_a10_free FROM t.i31 \gset

-- Pomocné: čas „pred n dňami o h. hodine miestneho času“ (pevná hodina cez deň, aby dvojica časov nikdy neprešla cez polnoc, nech sa test spustí kedykoľvek).
CREATE FUNCTION t.at(n int, h numeric) RETURNS timestamptz LANGUAGE sql STABLE AS $$
  SELECT ((date_trunc('day', now() AT TIME ZONE 'Europe/Bratislava') - n * interval '1 day' + h * interval '1 hour') AT TIME ZONE 'Europe/Bratislava') $$;
CREATE FUNCTION t.item(code text, dir text, at_t timestamptz) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$ SELECT jsonb_build_object('code', code, 'direction', dir, 'at_time', to_jsonb(at_t)) $$;
GRANT EXECUTE ON FUNCTION t.at(int, numeric), t.item(text, text, timestamptz) TO PUBLIC;
-- Počty riadkov na kontrolu vedľajších účinkov
CREATE FUNCTION t.cnt() RETURNS text LANGUAGE sql AS $$
  SELECT (SELECT count(*) FROM public.punches) || '/' || (SELECT count(*) FROM public.corrections) || '/' || (SELECT count(*) FROM public.punch_void_requests) || '/' || (SELECT count(*) FROM public.audit_log) $$;
CREATE FUNCTION t.pend_c(uid uuid) RETURNS bigint LANGUAGE sql AS $$ SELECT count(*) FROM public.corrections WHERE user_id = uid AND status = 'pending' $$;

-- ===== 1. štruktúra a práva
SELECT t.ok((SELECT count(*) = 5 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('kiosk_month', 'kiosk_month_settings', 'kiosk_month_plan', 'kiosk_correction_request', 'kiosk_void_request')),
            'päť nových funkcií existuje');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('kiosk_month', 'kiosk_month_settings', 'kiosk_month_plan', 'kiosk_correction_request', 'kiosk_void_request')
                          AND (NOT p.prosecdef OR p.proconfig IS NULL OR NOT 'search_path=""' = ANY (p.proconfig))), 'nové funkcie sú SECURITY DEFINER s prázdnym search_path');
SELECT t.ok(has_function_privilege('anon', 'public.kiosk_month(text, text, uuid, date)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_month(text, text, uuid, date)', 'EXECUTE')
        AND has_function_privilege('anon', 'public.kiosk_correction_request(text, text, uuid, jsonb, text)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_correction_request(text, text, uuid, jsonb, text)', 'EXECUTE')
        AND has_function_privilege('anon', 'public.kiosk_void_request(text, text, uuid, bigint, text)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.kiosk_void_request(text, text, uuid, bigint, text)', 'EXECUTE')
        AND has_function_privilege('service_role', 'public.kiosk_month(text, text, uuid, date)', 'EXECUTE'),
            'práva: tri funkcie kiosku smie volať neprihlásený aj prihlásený klient aj serverová rola');
SELECT t.ok(NOT has_function_privilege('anon', 'public.kiosk_month_settings(uuid, uuid, date)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.kiosk_month_settings(uuid, uuid, date)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.kiosk_month_plan(uuid, uuid, date)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.kiosk_month_plan(uuid, uuid, date)', 'EXECUTE')
        AND has_function_privilege('service_role', 'public.kiosk_month_settings(uuid, uuid, date)', 'EXECUTE') AND has_function_privilege('service_role', 'public.kiosk_month_plan(uuid, uuid, date)', 'EXECUTE'),
            'práva: interné čítanie nastavení a plánu len pre serverovú rolu');
SET ROLE anon;
SELECT t.must_fail('SELECT public.kiosk_month_settings(''' || :'org_a' || ''', ''' || :'A2' || ''', current_date)', 'permission denied%');
SELECT t.must_fail('SELECT public.kiosk_month_plan(''' || :'org_a' || ''', ''' || :'A2' || ''', current_date)', 'permission denied%');
RESET ROLE;
SET ROLE authenticated;
SELECT t.must_fail('SELECT public.kiosk_month_settings(''' || :'org_a' || ''', ''' || :'A2' || ''', current_date)', 'permission denied%');
RESET ROLE;

-- ===== 2. kľúč kiosku a identifikácia: jedna odpoveď na všetko zlé
SELECT t.err('SELECT t.km(''' || repeat('9', 64) || ''', t.fp(''A2-karta''), NULL, NULL)') AS e_key1 \gset
SELECT t.err('SELECT t.km(''xyz'', t.fp(''A2-karta''), NULL, NULL)') AS e_key2 \gset
SELECT t.ok(:'e_key1' LIKE '28000%' AND :'e_key1' = :'e_key2', 'neplatný kľúč kiosku dáva pri každej z troch funkcií chybu 28000 a rovnakú správu');
SELECT t.ok(t.err('SELECT t.kcr(''' || repeat('9', 64) || ''', t.fp(''A2-karta''), NULL, ''[]''::jsonb, ''dôvod'')') LIKE '28000%'
        AND t.err('SELECT t.kvr(''' || repeat('9', 64) || ''', t.fp(''A2-karta''), NULL, 1, ''dôvod'')') LIKE '28000%', 'neplatný kľúč: chyba aj pri žiadostiach');
SELECT t.km(:'K1', t.fp('nikto'), NULL, NULL) ->> 'result' AS r_unk1 \gset
SELECT t.km(:'K1', NULL, gen_random_uuid(), NULL) ->> 'result' AS r_unk2 \gset
SELECT t.km(:'K1', NULL, NULL, NULL) ->> 'result' AS r_unk3 \gset
SELECT t.km(:'K1', t.fp('A2-karta'), gen_random_uuid(), NULL) ->> 'result' AS r_unk4 \gset
SELECT t.km(:'K1', 'nie-je-odtlacok', NULL, NULL) ->> 'result' AS r_unk5 \gset
SELECT t.km(:'KB', t.fp('A2-karta'), NULL, NULL) ->> 'result' AS r_unk6 \gset
SELECT t.km(:'K1', t.fp('B2-karta'), NULL, NULL) ->> 'result' AS r_unk7 \gset
SELECT t.ok(:'r_unk1' = 'not_valid' AND :'r_unk2' = 'not_valid' AND :'r_unk3' = 'not_valid' AND :'r_unk4' = 'not_valid' AND :'r_unk5' = 'not_valid' AND :'r_unk6' = 'not_valid' AND :'r_unk7' = 'not_valid',
            'neznáma karta, neznáma vstupenka, nič, obe naraz, zlý tvar odtlačku, karta z inej organizácie: vždy not_valid');
SELECT t.ok((t.km(:'K1', t.fp('nikto'), NULL, NULL)) = '{"result": "not_valid"}'::jsonb, 'odpoveď not_valid nenesie žiadny ďalší údaj');
SELECT t.ok(t.kcr(:'K1', t.fp('nikto'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10))), 'Zabudnutý príchod') ->> 'result' = 'not_valid'
        AND t.kvr(:'K1', t.fp('nikto'), NULL, :pid_a2, 'Omyl pri razení') ->> 'result' = 'not_valid'
        AND t.kcr(:'KB', t.fp('A2-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10))), 'Zabudnutý príchod') ->> 'result' = 'not_valid'
        AND t.kvr(:'KB', t.fp('A2-karta'), NULL, :pid_a2, 'Omyl pri razení') ->> 'result' = 'not_valid', 'neznáma karta a karta z inej organizácie: not_valid aj pri žiadostiach');

-- ===== 3. Môj mesiac (kiosk_month)
SELECT public.settings_month_now() = :'m_cur'::date AS same_month \gset
SELECT t.ok(:'same_month' = 't', 'príprava: mesiac z prípravy je aktuálny mesiac');
SELECT t.cnt() AS cnt_pred \gset
SELECT t.km(:'K1', t.fp('A2-karta'), NULL, :'m_prev') AS j2p \gset
SELECT t.km(:'K1', t.fp('A2-karta'), NULL, NULL) AS j2c \gset
SELECT t.km(:'K1', t.fp('A2-karta'), NULL, (:'m_prev'::date + 12)) AS j2p12 \gset
SELECT t.ok(:'j2p'::jsonb ->> 'result' = 'ok' AND :'j2p'::jsonb ->> 'month' = to_char(:'m_prev'::date, 'YYYY-MM') AND (:'j2p'::jsonb ->> 'daily_fund')::numeric = 7.5, 'A2, predchádzajúci mesiac: ok, mesiac a denný fond');
SELECT t.ok(jsonb_array_length(:'j2p'::jsonb -> 'punches') = (SELECT count(*) FROM public.punches p WHERE p.user_id = :'A2'
              AND p.client_time >= :'m_prev'::date::timestamp AT TIME ZONE 'Europe/Bratislava' AND p.client_time < :'m_cur'::date::timestamp AT TIME ZONE 'Europe/Bratislava')
        AND :'j2p'::jsonb #>> '{punches,0,code}' = 'WORK' AND :'j2p'::jsonb #>> '{punches,0,direction}' = 'IN' AND :'j2p'::jsonb #>> '{punches,1,direction}' = 'OUT'
        AND (:'j2p'::jsonb #>> '{punches,0,voided}') = 'false' AND (:'j2p'::jsonb #>> '{punches,0,id}')::bigint = :pid_a2,
            'razenia mesiaca sú v poradí času a nie sú zneplatnené');
SELECT t.ok(:'j2p'::jsonb #>> '{punches,0,client_time}' = to_char(((:'m_prev'::date + 4 + time '08:00')::timestamp AT TIME ZONE 'Europe/Bratislava') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
            'čas razenia sa vracia v UTC ako text so sekundami a milisekundami (rovnako ako kiosk_tap)');
SELECT t.ok(:'j2p'::jsonb -> 'pending_voids' = jsonb_build_array(:pid_a2) AND jsonb_array_length(:'j2p'::jsonb -> 'pending_corrections') = 1 AND :'j2p'::jsonb #>> '{pending_corrections,0,code}' = 'WORK'
        AND :'j2p'::jsonb #>> '{pending_corrections,0,direction}' = 'IN', 'čakajúca žiadosť o zneplatnenie (id razenia) a čakajúca oprava sú vo výpise');
SELECT t.ok(:'j2p'::jsonb #>> '{settings,version,origin}' = 'access' AND :'j2p'::jsonb #>> '{settings,version,valid_from}' = to_char(:'m_prev'::date, 'YYYY-MM')
        AND (:'j2p'::jsonb #>> '{settings,max_drift_min}')::int = 12 AND :'j2p'::jsonb #>> '{settings,config,holidays,0,name}' = 'Štedrý deň' AND :'j2p'::jsonb -> 'settings' -> 'closure' = 'null'::jsonb,
            'nastavenia: verzia z Accessu platná pre mesiac, odchýlka času z nastavení organizácie, obsah verzie, mesiac nie je uzavretý');
SELECT t.ok(:'j2p'::jsonb -> 'plan' = jsonb_build_object('month', to_char(:'m_prev'::date, 'YYYY-MM'), 'version_id', :'V2', 'employment_pct', 100, 'fund_id', 1, 'day_types', '["PP","PP","VN"]'::jsonb,
            'expected_min', '[450,450,0]'::jsonb, 'regime_ids', '[0,1,0]'::jsonb, 'window_start_min', 360, 'window_end_min', 1020), 'plán z Accessu je presne podľa tabuľky plánu');
SELECT t.ok(:'j2c'::jsonb ->> 'month' = to_char(:'m_cur'::date, 'YYYY-MM') AND :'j2c'::jsonb -> 'plan' ->> 'month' = to_char(:'m_cur'::date, 'YYYY-MM')
        AND :'j2c'::jsonb #> '{plan,regime_ids}' = 'null'::jsonb AND :'j2c'::jsonb #> '{plan,window_start_min}' = 'null'::jsonb AND :'j2c'::jsonb #> '{plan,day_types}' = '["PP","VN"]'::jsonb,
            'bez zadaného mesiaca je to aktuálny mesiac; prázdne polia plánu sú JSON null');
SELECT t.ok(jsonb_array_length(:'j2c'::jsonb -> 'punches') = (SELECT count(*) FROM public.punches p WHERE p.user_id = :'A2'
              AND p.client_time >= :'m_cur'::date::timestamp AT TIME ZONE 'Europe/Bratislava' AND p.client_time < (:'m_cur'::date + interval '1 month')::timestamp AT TIME ZONE 'Europe/Bratislava'),
            'aktuálny mesiac: počet razení sedí s tabuľkou');
SELECT t.ok(:'j2p12'::jsonb ->> 'month' = to_char(:'m_prev'::date, 'YYYY-MM') AND :'j2p12'::jsonb ->> 'result' = 'ok', 'mesiac sa dá zadať ľubovoľným dňom (12. v mesiaci)');
SELECT t.ok(t.km(:'K1', t.fp('A2-karta'), NULL, :'m_old') ->> 'result' = 'bad_month' AND t.km(:'K1', t.fp('A2-karta'), NULL, :'m_next') ->> 'result' = 'bad_month'
        AND t.km(:'K1', t.fp('A2-karta'), NULL, '2020-01-15') ->> 'result' = 'bad_month' AND t.km(:'K1', t.fp('A2-karta'), NULL, '2099-01-01') ->> 'result' = 'bad_month',
            'povolený je len aktuálny a predchádzajúci mesiac (staršie a budúce: bad_month)');
SELECT t.ok(t.cnt() = :'cnt_pred', 'čítanie (kiosk_month) nezmenilo žiadne razenie, opravu, žiadosť ani audit');
-- A3: aktuálny mesiac je uzavretý a snímka pripína terminálovú verziu V1; plán patrí len verzii V1 (terminálová), takže pre A3 nie je
SELECT t.km(:'K1', t.fp('A3-karta'), NULL, NULL) AS j3c \gset
SELECT t.km(:'K1', t.fp('A3-karta'), NULL, :'m_prev') AS j3p \gset
SELECT t.ok(:'j3c'::jsonb #>> '{settings,version,origin}' = 'terminal' AND :'j3c'::jsonb #>> '{settings,closure,pinned}' = 'true' AND (:'j3c'::jsonb #>> '{settings,closure,daily_fund}')::numeric = 7.5
        AND :'j3c'::jsonb #>> '{settings,closure,last_record_hash}' = 'abc' AND :'j3c'::jsonb -> 'plan' = 'null'::jsonb, 'uzavretý mesiac: verzia pripnutá snímkou (terminálová), snímka v odpovedi, bez plánu');
SELECT t.ok(:'j3p'::jsonb #>> '{settings,version,origin}' = 'access' AND :'j3p'::jsonb -> 'plan' = 'null'::jsonb AND :'j3p'::jsonb -> 'settings' -> 'closure' = 'null'::jsonb,
            'zamestnanec bez plánu v tejto verzii: plán je null (plán z inej verzie sa nepoužije)');
-- B2 (organizácia B, kiosk KB): vlastné nastavenia, nič z organizácie A
SELECT t.km(:'KB', t.fp('B2-karta'), NULL, :'m_prev') AS jb \gset
SELECT t.ok(:'jb'::jsonb ->> 'result' = 'ok' AND jsonb_array_length(:'jb'::jsonb -> 'punches') = (SELECT count(*) FROM public.punches p WHERE p.user_id = :'B2'
              AND p.client_time >= :'m_prev'::date::timestamp AT TIME ZONE 'Europe/Bratislava' AND p.client_time < :'m_cur'::date::timestamp AT TIME ZONE 'Europe/Bratislava') AND :'jb'::jsonb #>> '{settings,version,origin}' = 'terminal'
        AND :'jb'::jsonb -> 'plan' = 'null'::jsonb AND :'jb'::jsonb #>> '{settings,version,id}' = '11000000-0000-4000-8000-0000000000b1' AND jsonb_array_length(:'jb'::jsonb -> 'pending_voids') = 0,
            'organizácia B: vlastná verzia nastavení, vlastné razenie, bez údajov organizácie A');
SELECT t.ok(NOT (:'jb'::jsonb::text LIKE '%Štedrý%') AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(:'jb'::jsonb -> 'punches') e
              WHERE NOT EXISTS (SELECT 1 FROM public.punches p WHERE p.id = (e ->> 'id')::bigint AND p.user_id = :'B2')), 'v odpovedi organizácie B nie je nič z organizácie A (všetky razenia patria B2)');

-- ===== 4. zhoda zrkadiel so skutočnými funkciami (zrkadlo nastavení s settings_for_month z 0022; plán proti ručne zostavenému očakávaniu)
SELECT t.ok(public.kiosk_month_settings(:'org_a', :'A2', :'m_prev') = t.sfm(:'A1', :'m_prev', :'A2') AND public.kiosk_month_settings(:'org_a', :'A2', :'m_cur') = t.sfm(:'A1', :'m_cur', :'A2')
        AND public.kiosk_month_settings(:'org_a', :'A2', :'m_old') = t.sfm(:'A1', :'m_old', :'A2') AND public.kiosk_month_settings(:'org_a', :'A2', :'m_next') = t.sfm(:'A1', :'m_next', :'A2'),
            'zrkadlo nastavení = settings_for_month z 0022 (A2: predchádzajúci, aktuálny, starší aj budúci mesiac)');
SELECT t.ok(public.kiosk_month_settings(:'org_a', :'A3', :'m_cur') = t.sfm(:'A1', :'m_cur', :'A3') AND public.kiosk_month_settings(:'org_a', :'A3', :'m_prev') = t.sfm(:'A1', :'m_prev', :'A3')
        AND public.kiosk_month_settings(:'org_b', :'B2', :'m_prev') = t.sfm(:'B1', :'m_prev', :'B2'),
            'zrkadlo nastavení = settings_for_month (A3 s uzavretým mesiacom a pripnutou verziou, B2 z druhej organizácie)');
SELECT t.ok(public.kiosk_month_settings(:'org_a', :'A2', :'m_prev' ::date + 17) = public.kiosk_month_settings(:'org_a', :'A2', :'m_prev'), 'zrkadlo nastavení: ľubovoľný deň mesiaca = ten istý mesiac');
SELECT t.ok(public.kiosk_month_plan(:'org_a', :'A2', :'m_prev') = (:'j2p'::jsonb -> 'plan') AND public.kiosk_month_plan(:'org_a', :'A3', :'m_prev') IS NULL AND public.kiosk_month_plan(:'org_a', :'A3', :'m_cur') IS NULL
        AND public.kiosk_month_plan(:'org_b', :'B2', :'m_prev') IS NULL AND public.kiosk_month_plan(:'org_a', :'A2', :'m_old') IS NULL AND public.kiosk_month_plan(:'org_b', :'A2', :'m_prev') IS NULL,
            'zrkadlo plánu: A2 má plán, A3 (plán v inej verzii a uzavretý mesiac), B2 (terminálová verzia), mesiac pred Accessom aj zámena organizácie dávajú NULL');
-- uzavretie mesiaca A2 snímkou pripnutou na terminálovú verziu: nastavenia aj plán idú podľa snímky (plán zmizne, lebo verzia nie je z Accessu)
INSERT INTO public.month_closures (user_id, year, month, closed_by) VALUES (:'A2', extract(year FROM :'m_prev'::date)::int, extract(month FROM :'m_prev'::date)::int, :'A1');
INSERT INTO public.month_closure_snapshots (organization_id, user_id, settings_version_id, year, month, daily_fund, punches_count, last_record_hash, result)
VALUES (:'org_a', :'A2', :'V1', extract(year FROM :'m_prev'::date)::int, extract(month FROM :'m_prev'::date)::int, 7.5, 2, 'def', '{"totals": {"work": 240}}');
SELECT t.ok(public.kiosk_month_settings(:'org_a', :'A2', :'m_prev') = t.sfm(:'A1', :'m_prev', :'A2') AND public.kiosk_month_settings(:'org_a', :'A2', :'m_prev') #>> '{version,origin}' = 'terminal'
        AND public.kiosk_month_settings(:'org_a', :'A2', :'m_prev') #>> '{closure,pinned}' = 'true' AND public.kiosk_month_plan(:'org_a', :'A2', :'m_prev') IS NULL
        AND public.kiosk_month_settings(:'org_a', :'A2', :'m_cur') #>> '{version,origin}' = 'access',
            'uzavretý mesiac sa riadi snímkou (pripnutá verzia), ostatné mesiace zamestnanca nie');
-- uzavretie bez snímky (staršia uzávierka): verzia platná pre mesiac, closure bez pripnutia
DELETE FROM public.month_closure_snapshots WHERE user_id = :'A2';
SELECT t.ok(public.kiosk_month_settings(:'org_a', :'A2', :'m_prev') = t.sfm(:'A1', :'m_prev', :'A2') AND public.kiosk_month_settings(:'org_a', :'A2', :'m_prev') #>> '{closure,pinned}' = 'false'
        AND public.kiosk_month_settings(:'org_a', :'A2', :'m_prev') #>> '{version,origin}' = 'access', 'uzavretý mesiac bez snímky: verzia platná pre mesiac, pripnutie nie je (zhoda s settings_for_month)');
DELETE FROM public.month_closures WHERE user_id = :'A2';

-- ===== 5. žiadosť o opravu (kiosk_correction_request): neplatné požiadavky, potom úspešné, duplicity a všetko-alebo-nič
SELECT t.cnt() AS cnt_c0 \gset
SELECT t.kcr(:'K1', t.fp('A6-karta'), NULL, NULL, 'Zabudnutý príchod') ->> 'result' AS b1,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, '[]'::jsonb, 'Zabudnutý príchod') ->> 'result' AS b2,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, '{}'::jsonb, 'Zabudnutý príchod') ->> 'result' AS b3,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10)), t.item('WORK', 'OUT', t.at(3, 11)), t.item('WORK', 'IN', t.at(3, 12))), 'Zabudnutý príchod') ->> 'result' AS b4,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10))), 'ab') ->> 'result' AS b5,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10))), NULL) ->> 'result' AS b6,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10))), '   ') ->> 'result' AS b7,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10))), repeat('x', 501)) ->> 'result' AS b8,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(jsonb_build_object('code', 'WORK', 'direction', 'XX', 'at_time', to_jsonb(t.at(3, 10)))), 'Zabudnutý príchod') ->> 'result' AS b9,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(jsonb_build_object('code', 'WORK', 'direction', 'IN', 'at_time', 'včera ráno')), 'Zabudnutý príchod') ->> 'result' AS b10,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(jsonb_build_object('code', 'WORK', 'direction', 'IN')), 'Zabudnutý príchod') ->> 'result' AS b11,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(jsonb_build_object('code', 5, 'direction', 'IN', 'at_time', to_jsonb(t.at(3, 10)))), 'Zabudnutý príchod') ->> 'result' AS b12,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, '["WORK"]'::jsonb, 'Zabudnutý príchod') ->> 'result' AS b13,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('DOCTOR', 'IN', t.at(3, 12)), t.item('WORK', 'IN', t.at(3, 13))), 'Prerušenie') ->> 'result' AS b14,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('DOCTOR', 'OUT', t.at(3, 12)), t.item('WORK', 'OUT', t.at(3, 13))), 'Prerušenie') ->> 'result' AS b15,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 12)), t.item('DOCTOR', 'OUT', t.at(3, 13))), 'Prerušenie') ->> 'result' AS b16 \gset
SELECT t.ok(:'b1' = 'bad_request' AND :'b2' = 'bad_request' AND :'b3' = 'bad_request' AND :'b4' = 'bad_request' AND :'b5' = 'bad_request' AND :'b6' = 'bad_request' AND :'b7' = 'bad_request' AND :'b8' = 'bad_request'
        AND :'b9' = 'bad_request' AND :'b10' = 'bad_request' AND :'b11' = 'bad_request' AND :'b12' = 'bad_request' AND :'b13' = 'bad_request' AND :'b14' = 'bad_request' AND :'b15' = 'bad_request' AND :'b16' = 'bad_request',
            'zlý tvar požiadavky (žiadne položky, tri položky, krátky dôvod, zlý smer, zlý čas, chýbajúce polia, zlé typy, nesprávne poradie smerov prerušenia) je bad_request');
SELECT t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('NEEXISTUJE', 'IN', t.at(3, 10))), 'Zabudnutý príchod') ->> 'result' AS c_code,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', now() - interval '15 days')), 'Zabudnutý príchod') ->> 'result' AS c_old,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', now() + interval '11 minutes')), 'Zabudnutý príchod') ->> 'result' AS c_fut,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('DOCTOR', 'OUT', t.at(3, 13)), t.item('WORK', 'IN', t.at(3, 12))), 'Prerušenie') ->> 'result' AS c_inv,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('DOCTOR', 'OUT', t.at(3, 13)), t.item('WORK', 'IN', t.at(3, 13))), 'Prerušenie') ->> 'result' AS c_eq,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('DOCTOR', 'OUT', t.at(3, 23)), t.item('WORK', 'IN', t.at(2, 1))), 'Prerušenie') ->> 'result' AS c_day,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('DOCTOR', 'OUT', t.at(3, 12)), t.item('NEEXISTUJE', 'IN', t.at(3, 13))), 'Prerušenie') ->> 'result' AS c_code2,
       t.kcr(:'K1', t.fp('A3-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', now() - interval '1 minute')), 'Zabudnutý príchod') ->> 'result' AS c_closed \gset
SELECT t.ok(:'c_code' = 'bad_code' AND :'c_code2' = 'bad_code' AND :'c_old' = 'bad_time' AND :'c_fut' = 'bad_time' AND :'c_inv' = 'bad_time' AND :'c_eq' = 'bad_time' AND :'c_day' = 'bad_time',
            'neznámy kód: bad_code; čas starší ako 14 dní, o viac ako 10 minút v budúcnosti, prerušenie od-do v opačnom poradí, s rovnakým časom alebo cez polnoc: bad_time');
SELECT t.ok(:'c_closed' = 'closed_month', 'uzavretý mesiac zamestnanca: closed_month');
SELECT t.ok(t.cnt() = :'cnt_c0', 'žiadna z neplatných žiadostí nič nezapísala (ani počet razení, opráv, žiadostí, audit)');
-- úspešné žiadosti
SELECT t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10))), '  Zabudnutý príchod  ') ->> 'result' AS o1 \gset
SELECT t.ok(:'o1' = 'ok' AND t.pend_c(:'A6') = 1 AND EXISTS (SELECT 1 FROM public.corrections c WHERE c.user_id = :'A6' AND c.code = 'WORK' AND c.direction = 'IN' AND c.at_time = t.at(3, 10)
              AND c.status = 'pending' AND c.reason = 'Zabudnutý príchod' AND c.decided_by IS NULL), 'jedno chýbajúce razenie: čakajúca oprava, dôvod bez okrajových medzier');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.corrections c WHERE c.user_id = :'A6' AND ((to_jsonb(c) ->> 'auto_approved') = 'true' OR (to_jsonb(c) ->> 'device_verified') = 'true')),
            'kiosk nikdy nenastaví automatické schválenie ani overenie zariadenia');
SELECT t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10))), 'Zabudnutý príchod') ->> 'result' AS o1b,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('DOCTOR', 'IN', t.at(3, 10))), 'Zabudnutý príchod') ->> 'result' AS o1c \gset
SELECT t.ok(:'o1b' = 'duplicate' AND :'o1c' = 'duplicate' AND t.pend_c(:'A6') = 1, 'rovnaká žiadosť (aj s iným kódom, rovnaký smer a čas): duplicate, nič nepribudlo');
SELECT t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('DOCTOR', 'OUT', t.at(3, 12)), t.item('WORK', 'IN', t.at(3, 13))), 'Návšteva lekára') ->> 'result' AS o2 \gset
SELECT t.ok(:'o2' = 'ok' AND t.pend_c(:'A6') = 3 AND EXISTS (SELECT 1 FROM public.corrections c WHERE c.user_id = :'A6' AND c.code = 'DOCTOR' AND c.direction = 'OUT' AND c.at_time = t.at(3, 12))
        AND EXISTS (SELECT 1 FROM public.corrections c WHERE c.user_id = :'A6' AND c.code = 'WORK' AND c.direction = 'IN' AND c.at_time = t.at(3, 13)), 'prerušenie od-do: odchod s kódom a návrat, obe čakajúce');
-- všetko alebo nič: druhá položka je duplicita, prvá sa nesmie uložiť
SELECT t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('DOCTOR', 'OUT', t.at(3, 12) + interval '30 minutes'), t.item('WORK', 'IN', t.at(3, 13))), 'Návšteva lekára') ->> 'result' AS o3 \gset
SELECT t.ok(:'o3' = 'duplicate' AND t.pend_c(:'A6') = 3 AND NOT EXISTS (SELECT 1 FROM public.corrections c WHERE c.user_id = :'A6' AND c.at_time = t.at(3, 12) + interval '30 minutes'),
            'všetko alebo nič: pri duplicite druhej položky sa neuloží ani prvá');
-- hranica 20 čakajúcich žiadostí (A8 má 19)
SELECT t.kcr(:'K1', t.fp('A8-karta'), NULL, jsonb_build_array(t.item('DOCTOR', 'OUT', t.at(3, 12)), t.item('WORK', 'IN', t.at(3, 13))), 'Návšteva lekára') ->> 'result' AS m1 \gset
SELECT t.ok(:'m1' = 'too_many' AND t.pend_c(:'A8') = 19, 'prerušenie by prekročilo 20 čakajúcich: too_many a nič sa neuložilo (ani prvá položka)');
SELECT t.kcr(:'K1', t.fp('A8-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 10))), 'Zabudnutý príchod') ->> 'result' AS m2 \gset
SELECT t.kcr(:'K1', t.fp('A8-karta'), NULL, jsonb_build_array(t.item('WORK', 'OUT', t.at(3, 11))), 'Zabudnutý odchod') ->> 'result' AS m3 \gset
SELECT t.ok(:'m2' = 'ok' AND :'m3' = 'too_many' AND t.pend_c(:'A8') = 20, 'dvadsiata čakajúca žiadosť prejde, ďalšia: too_many');
-- audit: bez dôvodu a času, len spôsob a počet
SELECT t.ok((SELECT count(*) = 2 FROM public.audit_log WHERE actor = :'A6' AND action = 'kiosk.correction_requested')
        AND NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'kiosk.correction_requested' AND (details - 'via' - 'count') <> '{}'::jsonb)
        AND (SELECT jsonb_agg(details ORDER BY id) FROM public.audit_log WHERE actor = :'A6' AND action = 'kiosk.correction_requested') = '[{"via": "card", "count": 1}, {"via": "card", "count": 2}]'::jsonb,
            'audit kiosk.correction_requested: len spôsob (card) a počet položiek, bez dôvodu a času; neúspešné žiadosti auditom neprešli');

-- ===== 6. žiadosť o zneplatnenie (kiosk_void_request)
SELECT t.cnt() AS cnt_v0 \gset
SELECT t.kvr(:'K1', t.fp('A6-karta'), NULL, NULL, 'Omylom priložená karta') ->> 'result' AS vb1,
       t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_2d, 'ab') ->> 'result' AS vb2,
       t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_2d, NULL) ->> 'result' AS vb3,
       t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_2d, repeat('x', 501)) ->> 'result' AS vb4,
       t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a2, 'Omylom priložená karta') ->> 'result' AS vn1,
       t.kvr(:'K1', t.fp('A6-karta'), NULL, 999999999, 'Omylom priložená karta') ->> 'result' AS vn2,
       t.kvr(:'KB', t.fp('B2-karta'), NULL, :pid_a2, 'Omylom priložená karta') ->> 'result' AS vn3,
       t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_20d, 'Omylom priložená karta') ->> 'result' AS vo,
       t.kvr(:'K1', t.fp('A3-karta'), NULL, :pid_a3, 'Omylom priložená karta') ->> 'result' AS vc,
       t.kvr(:'K1', t.fp('A10-karta'), NULL, :pid_a10_free, 'Omylom priložená karta') ->> 'result' AS vm \gset
SELECT t.ok(:'vb1' = 'bad_request' AND :'vb2' = 'bad_request' AND :'vb3' = 'bad_request' AND :'vb4' = 'bad_request', 'zneplatnenie: chýbajúce razenie alebo zlý dôvod je bad_request');
SELECT t.ok(:'vn1' = 'not_found' AND :'vn2' = 'not_found' AND :'vn3' = 'not_found', 'cudzie razenie (iný zamestnanec, iná organizácia) a neexistujúce razenie majú rovnakú odpoveď not_found');
SELECT t.ok(:'vo' = 'too_old' AND :'vc' = 'closed_month' AND :'vm' = 'too_many', 'razenie staršie ako 14 dní: too_old; uzavretý mesiac: closed_month; 20 čakajúcich žiadostí: too_many');
SELECT t.ok(t.cnt() = :'cnt_v0', 'žiadna z neplatných žiadostí o zneplatnenie nič nezapísala');
SELECT t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_2d, '  Omylom priložená karta ') ->> 'result' AS v_ok \gset
SELECT t.ok(:'v_ok' = 'ok' AND EXISTS (SELECT 1 FROM public.punch_void_requests r WHERE r.punch_id = :pid_a6_2d AND r.user_id = :'A6' AND r.requested_by = :'A6' AND r.status = 'pending' AND r.reason = 'Omylom priložená karta')
        AND EXISTS (SELECT 1 FROM public.punches p WHERE p.id = :pid_a6_2d AND p.voided_at IS NULL), 'žiadosť o zneplatnenie: vznikla čakajúca žiadosť, razenie sa samo nezneplatnilo');
SELECT t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_2d, 'Omylom priložená karta') ->> 'result' AS v_dup \gset
SELECT t.ok(:'v_dup' = 'duplicate' AND (SELECT count(*) = 1 FROM public.punch_void_requests WHERE punch_id = :pid_a6_2d), 'druhá žiadosť na to isté razenie: duplicate');
SELECT t.ok((SELECT count(*) = 1 FROM public.audit_log WHERE actor = :'A6' AND action = 'void_requested')
        AND (SELECT details FROM public.audit_log WHERE actor = :'A6' AND action = 'void_requested') ->> 'via' = 'kiosk'
        AND ((SELECT details FROM public.audit_log WHERE actor = :'A6' AND action = 'void_requested') - 'request_id' - 'punch_id' - 'via') = '{}'::jsonb,
            'audit void_requested z kiosku: len id žiadosti, id razenia a via = kiosk, bez dôvodu');
-- schválenie vedúcim (správca A1) cez decide_punch_void a potom opäť žiadosť na zneplatnené razenie
SELECT t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_3d, 'Omylom priložená karta') ->> 'result' AS v_ok3 \gset
SELECT id AS rid3 FROM public.punch_void_requests WHERE punch_id = :pid_a6_3d \gset
SELECT t.decide_void(:'A1', :'rid3'::uuid, true);
SELECT t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_3d, 'Omylom priložená karta') ->> 'result' AS v_av \gset
SELECT t.ok(:'v_ok3' = 'ok' AND :'v_av' = 'already_voided' AND (SELECT voided_at IS NOT NULL FROM public.punches WHERE id = :pid_a6_3d), 'schválená žiadosť zneplatnila razenie a ďalšia žiadosť naň je already_voided');
-- zamietnutá žiadosť sa dá podať znova (unikátny index platí len pre čakajúce a schválené)
SELECT t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_4d, 'Omylom priložená karta') ->> 'result' AS v_ok4 \gset
SELECT id AS rid4 FROM public.punch_void_requests WHERE punch_id = :pid_a6_4d \gset
SELECT t.decide_void(:'A1', :'rid4'::uuid, false);
SELECT t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_4d, 'Omylom priložená karta, skúšam znova') ->> 'result' AS v_again \gset
SELECT t.ok(:'v_ok4' = 'ok' AND :'v_again' = 'ok' AND (SELECT count(*) = 2 FROM public.punch_void_requests WHERE punch_id = :pid_a6_4d), 'po zamietnutí sa dá žiadosť podať znova');
-- výpis mesiaca po týchto žiadostiach (razenia spred 3 a 4 dní môžu byť v aktuálnom alebo v predchádzajúcom mesiaci, preto sa skladajú oba)
SELECT t.km(:'K1', t.fp('A6-karta'), NULL, :'m_cur') AS j6c, t.km(:'K1', t.fp('A6-karta'), NULL, :'m_prev') AS j6p \gset
SELECT ((:'j6c'::jsonb -> 'punches') || (:'j6p'::jsonb -> 'punches')) AS j6pun, ((:'j6c'::jsonb -> 'pending_voids') || (:'j6p'::jsonb -> 'pending_voids')) AS j6pv \gset
SELECT t.ok((SELECT count(*) = 1 AND bool_and((e ->> 'voided')::boolean) FROM jsonb_array_elements(:'j6pun'::jsonb) e WHERE (e ->> 'id')::bigint = :pid_a6_3d)
        AND (SELECT count(*) = 1 AND bool_and(NOT (e ->> 'voided')::boolean) FROM jsonb_array_elements(:'j6pun'::jsonb) e WHERE (e ->> 'id')::bigint = :pid_a6_2d)
        AND :'j6pv'::jsonb @> jsonb_build_array(:pid_a6_4d, :pid_a6_2d) AND NOT (:'j6pv'::jsonb @> jsonb_build_array(:pid_a6_3d)),
            'výpis mesiaca: zneplatnené razenie má voided = true, razenie s čakajúcou žiadosťou je v pending_voids (a nie je zneplatnené)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.punches p WHERE p.id = :pid_a6_2d AND p.voided_at IS NOT NULL) AND (SELECT count(*) = 4 FROM public.punches WHERE user_id = :'A6'),
            'ani jedno razenie sa neodstránilo (zneplatnenie je len príznak)');

-- ===== 7. prihlásenie PIN-om (vstupenka) namiesto karty
SELECT t.login(:'K1', '9000004', '264913') ->> 'login_id' AS lid4 \gset
SELECT t.ok(:'lid4' <> '', 'príprava: PIN-ová vstupenka A4');
SELECT t.km(:'K1', NULL, :'lid4'::uuid, NULL) ->> 'result' AS lm \gset
SELECT t.kcr(:'K1', NULL, :'lid4'::uuid, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 9))), 'Zabudnutý príchod') ->> 'result' AS lc \gset
SELECT t.ok(:'lm' = 'ok' AND :'lc' = 'ok' AND t.pend_c(:'A4') = 1 AND (SELECT details FROM public.audit_log WHERE actor = :'A4' AND action = 'kiosk.correction_requested') = '{"via": "pin", "count": 1}'::jsonb,
            'PIN-ová vstupenka: výpis mesiaca aj žiadosť o opravu fungujú, audit nesie via = pin');
SELECT t.km(:'KB', NULL, :'lid4'::uuid, NULL) ->> 'result' AS lb \gset
SELECT t.km(:'K1', NULL, :'lid4'::uuid, NULL) ->> 'result' AS lk \gset
SELECT t.ok(:'lb' = 'not_valid' AND :'lk' = 'ok', 'vstupenka platí len na kiosku, ktorý ju vydal');

-- ===== 8. neaktívny účet (migrácia 0030): kiosk ho nepustí k mesiaci ani k žiadostiam; po aktivácii znova
SELECT t.sw(:'A1', :'A6', false) ->> 'changed' AS d1 \gset
SELECT t.km(:'K1', t.fp('A6-karta'), NULL, NULL) ->> 'result' AS n1,
       t.kcr(:'K1', t.fp('A6-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 9))), 'Zabudnutý príchod') ->> 'result' AS n2,
       t.kvr(:'K1', t.fp('A6-karta'), NULL, :pid_a6_4d, 'Omylom priložená karta') ->> 'result' AS n3 \gset
SELECT t.ok(:'d1' = 'true' AND :'n1' = 'not_valid' AND :'n2' = 'not_valid' AND :'n3' = 'not_valid', 'deaktivovaný zamestnanec: not_valid pri výpise mesiaca aj pri oboch žiadostiach');
SELECT t.sw(:'A1', :'A6', true) ->> 'changed' AS d2 \gset
SELECT t.ok(:'d2' = 'true' AND t.km(:'K1', t.fp('A6-karta'), NULL, NULL) ->> 'result' = 'ok', 'po aktivácii kiosk zamestnanca znova pozná');
-- zrušená karta: kiosk ju nepozná
SELECT id AS card_a8_id FROM public.employee_cards WHERE user_id = :'A8' AND status = 'active' \gset
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.card_revoke(:'card_a8_id'::uuid);
RESET ROLE;
SELECT t.ok(t.km(:'K1', t.fp('A8-karta'), NULL, NULL) ->> 'result' = 'not_valid' AND t.kcr(:'K1', t.fp('A8-karta'), NULL, jsonb_build_array(t.item('WORK', 'IN', t.at(3, 9))), 'Zabudnutý príchod') ->> 'result' = 'not_valid',
            'zrušená karta: not_valid');

-- ===== 9. nezmenilo sa nič iné: existujúce funkcie, práva, politiky, stĺpce, spúšťače, tabuľky a prenos organizácie sú presne pôvodné
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav31 s WHERE s.k LIKE 'def:%' AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = substr(s.k, 5))),
            'všetky doterajšie funkcie sú presne rovnaké (text definície)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav31 s WHERE s.k LIKE 'acl:%' AND s.v IS DISTINCT FROM (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.oid::regprocedure::text = substr(s.k, 5))),
            'práva doterajších funkcií sú rovnaké');
SELECT t.ok((SELECT count(*) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace) = (SELECT count(*) FROM t.stav31 WHERE k LIKE 'def:%') + 5,
            'pribudlo presne päť funkcií');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav31 s WHERE s.k LIKE 'pol:%'
              AND s.v IS DISTINCT FROM (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND tablename = substr(s.k, 5))),
            'politiky RLS sú rovnaké');
SELECT t.ok((SELECT count(*) FROM t.stav31 WHERE k LIKE 'pol:%') = (SELECT count(DISTINCT tablename) FROM pg_policies WHERE schemaname = 'public'), 'žiadna tabuľka nezískala ani nestratila politiky');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav31 s WHERE s.k LIKE 'cols:%'
              AND s.v IS DISTINCT FROM (SELECT string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = substr(s.k, 6))),
            'stĺpce tabuliek sú rovnaké');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav31 s WHERE s.k LIKE 'colgrants:%'
              AND s.v IS DISTINCT FROM (SELECT md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name)) FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name = substr(s.k, 11))),
            'práva k stĺpcom sú rovnaké');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav31 s WHERE s.k LIKE 'trg:%' AND s.v IS DISTINCT FROM (SELECT pg_get_triggerdef(g.oid) FROM pg_trigger g WHERE g.tgname = substr(s.k, 5) AND NOT g.tgisinternal LIMIT 1))
        AND (SELECT count(*) FROM t.stav31 WHERE k LIKE 'trg:%') = (SELECT count(*) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace),
            'spúšťače sú rovnaké (aj reťaz razení punches_chain)');
SELECT t.ok((SELECT v FROM t.stav31 WHERE k = 'tables') = (SELECT string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public'), 'zoznam tabuliek je rovnaký');
SELECT t.ok((SELECT v FROM t.stav31 WHERE k = 'spec') = (SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s)
        AND (SELECT v FROM t.stav31 WHERE k = 'refs') = (SELECT md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r)
        AND (SELECT v FROM t.stav31 WHERE k = 'drift') = md5(org_transfer.drift_cols()::text), 'prenos organizácie (zoznam tabuliek, odkazy, kontrola stĺpcov) je nezmenený: 0031 nepridáva tabuľku ani stĺpec');
