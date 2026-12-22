SELECT 'table|' || table_name || '|' ||
  (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from %I.%I', table_schema, table_name), false, true, '')))[1]::text
FROM information_schema.tables
WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
ORDER BY table_name;
SELECT 'constraint|' || c.contype::text || '|' || count(*)
FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace
WHERE n.nspname = 'public' GROUP BY c.contype ORDER BY c.contype;
SELECT 'extension|' || extname || '|1' FROM pg_extension ORDER BY extname;
SELECT 'alembic|version|' || version_num FROM alembic_version;
SELECT 'server|version|' || current_setting('server_version');
