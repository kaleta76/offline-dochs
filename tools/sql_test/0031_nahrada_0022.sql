-- Napodobenina častí migrácií 0022 a 0024 pre test 0031. Migrácia 0022 sa v tomto teste nespúšťa (potrebuje súkromné balíky 0008 až 0015), preto sa k náhradným
-- tabuľkám z 0024_priprava.sql doplnia stĺpce, ktoré čítajú funkcie nastavení a plánu. Typy plánu sú orientačné (test ich len prenáša do JSON).
-- Skutočné funkcie settings_* z 0022 sa do testu vkladajú priamo zo súboru docs/migracie/0022_verzie_nastaveni.sql (tools/sql_test/0031.sh), aby zrkadlo
-- v 0031 nemohlo nepozorovane rozísť s originálom. Funkcia month_plan (0024) je v súkromnom balíku, preto tu ide len o náhradu, ktorá vráti NULL.
ALTER TABLE public.settings_versions
  ALTER COLUMN id SET DEFAULT gen_random_uuid(),
  ADD COLUMN IF NOT EXISTS ord int,
  ADD COLUMN IF NOT EXISTS origin text,
  ADD COLUMN IF NOT EXISTS valid_from date,
  ADD COLUMN IF NOT EXISTS reason text,
  ADD COLUMN IF NOT EXISTS config_version text,
  ADD COLUMN IF NOT EXISTS period_from date,
  ADD COLUMN IF NOT EXISTS period_to date,
  ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS config jsonb;
ALTER TABLE public.month_closure_snapshots
  ADD COLUMN IF NOT EXISTS daily_fund numeric,
  ADD COLUMN IF NOT EXISTS punches_count int,
  ADD COLUMN IF NOT EXISTS last_record_hash text,
  ADD COLUMN IF NOT EXISTS result jsonb;
ALTER TABLE public.employee_month_plan
  ADD COLUMN IF NOT EXISTS employment_pct int,
  ADD COLUMN IF NOT EXISTS fund_id int,
  ADD COLUMN IF NOT EXISTS day_types text[],
  ADD COLUMN IF NOT EXISTS expected_min smallint[],
  ADD COLUMN IF NOT EXISTS regime_ids smallint[],
  ADD COLUMN IF NOT EXISTS window_start_min int,
  ADD COLUMN IF NOT EXISTS window_end_min int;

-- Náhrada month_plan (skutočná je v súkromnom balíku 0024; tu stačí, aby existovala, 0031 ju nevolá, len kontroluje, že balík 0024 je nainštalovaný).
CREATE OR REPLACE FUNCTION public.month_plan(_month date DEFAULT NULL, _user uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$ SELECT NULL::jsonb $$;
