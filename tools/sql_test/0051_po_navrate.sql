SELECT t.ok(to_regnamespace('dochs_server') IS NULL AND to_regprocedure('public.server_alert_get()') IS NULL, 'po návrate nič neostalo');
