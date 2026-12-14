-- Creates roles and databases only; service schema changes are owned by EF Core migrations.
-- Passwords come from process environment variables; never commit real credentials.
-- Keep this bootstrap synchronized across the fiapx and fiapx-infra-db repositories.

\getenv identity_pwd IDENTITY_DB_PASSWORD
\getenv video_pwd VIDEO_DB_PASSWORD
\getenv notification_pwd NOTIFICATION_DB_PASSWORD

\if :{?identity_pwd}
\else
\echo 'IDENTITY_DB_PASSWORD is required'
\quit 3
\endif
\if :{?video_pwd}
\else
\echo 'VIDEO_DB_PASSWORD is required'
\quit 3
\endif
\if :{?notification_pwd}
\else
\echo 'NOTIFICATION_DB_PASSWORD is required'
\quit 3
\endif

SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'identity_svc', :'identity_pwd')
WHERE NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'identity_svc')
\gexec
ALTER ROLE identity_svc LOGIN PASSWORD :'identity_pwd';

SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'video_svc', :'video_pwd')
WHERE NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'video_svc')
\gexec
ALTER ROLE video_svc LOGIN PASSWORD :'video_pwd';

SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'notification_svc', :'notification_pwd')
WHERE NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'notification_svc')
\gexec
ALTER ROLE notification_svc LOGIN PASSWORD :'notification_pwd';

GRANT identity_svc, video_svc, notification_svc TO CURRENT_USER;

SELECT format('CREATE DATABASE %I OWNER %I', 'identity_db', 'identity_svc')
WHERE NOT EXISTS (SELECT 1 FROM pg_catalog.pg_database WHERE datname = 'identity_db')
\gexec
ALTER DATABASE identity_db OWNER TO identity_svc;
REVOKE ALL PRIVILEGES ON DATABASE identity_db FROM PUBLIC, video_svc, notification_svc;
GRANT CONNECT ON DATABASE identity_db TO identity_svc;

SELECT format('CREATE DATABASE %I OWNER %I', 'video_db', 'video_svc')
WHERE NOT EXISTS (SELECT 1 FROM pg_catalog.pg_database WHERE datname = 'video_db')
\gexec
ALTER DATABASE video_db OWNER TO video_svc;
REVOKE ALL PRIVILEGES ON DATABASE video_db FROM PUBLIC, identity_svc, notification_svc;
GRANT CONNECT ON DATABASE video_db TO video_svc;

SELECT format('CREATE DATABASE %I OWNER %I', 'notification_db', 'notification_svc')
WHERE NOT EXISTS (SELECT 1 FROM pg_catalog.pg_database WHERE datname = 'notification_db')
\gexec
ALTER DATABASE notification_db OWNER TO notification_svc;
REVOKE ALL PRIVILEGES ON DATABASE notification_db FROM PUBLIC, identity_svc, video_svc;
GRANT CONNECT ON DATABASE notification_db TO notification_svc;
