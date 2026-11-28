-- NOTE: change to your own passwords for production environments
\set pgpass `echo "$POSTGRES_PASSWORD"`

ALTER USER authenticator WITH PASSWORD :'pgpass';
ALTER USER pgbouncer WITH PASSWORD :'pgpass';
ALTER USER supabase_auth_admin WITH PASSWORD :'pgpass';
-- Stadtsammeln: ohne webhooks.sql (pg_net, Database Webhooks) gibt es supabase_functions_admin nicht.
ALTER USER supabase_storage_admin WITH PASSWORD :'pgpass';
