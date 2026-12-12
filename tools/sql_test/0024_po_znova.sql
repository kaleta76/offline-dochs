-- Kontrola po opätovnom spustení migrácie 0024 na databáze po návrate (migrácia je opakovateľná a návrat je vratný).
SELECT t.ok(to_regclass('public.kiosks') IS NOT NULL AND position('dochs.kiosk_id' IN pg_get_functiondef('public.punches_chain()'::regprocedure)) > 0, 'migrácia znova nasadená');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos pozná všetko');
SELECT t.ok(position('WHEN ''kiosk'' THEN ''public.kiosks''' IN pg_get_functiondef('public.org_import_check(uuid)'::regprocedure)) > 0, 'org_import_check pozná druh kiosk');
