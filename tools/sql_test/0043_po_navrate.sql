SELECT t.ok(to_regprocedure('public.my_approval_count()') IS NULL, 'po návrate funkcia nie je');
