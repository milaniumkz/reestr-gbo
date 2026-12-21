-- Deliberately not a product migration. Run by database operator only.
-- Credentials are provisioned separately, after verification of grants.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
CREATE ROLE ersi_reviewer_reader NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS;
ALTER ROLE ersi_reviewer_reader SET default_transaction_read_only=on;
ALTER ROLE ersi_reviewer_reader SET statement_timeout='2s';
ALTER ROLE ersi_reviewer_reader CONNECTION LIMIT 2;
CREATE SCHEMA ersi_review;
REVOKE ALL ON SCHEMA ersi_review FROM PUBLIC;

-- Organization ID is used only for deterministic grouping, never returned.
-- Do not expose potentially personal organization names, any raw statuses,
-- notes, contacts, document numbers, VINs, owners, photos or payments.
CREATE VIEW ersi_review.overview_v1 WITH (security_barrier=true) AS
WITH orgs AS (
  SELECT id, row_number() OVER (ORDER BY "createdAt", id) AS seq
  FROM public."Organization"
)
SELECT 'admin'::text AS mode,'dashboard'::text AS resource,1::bigint AS seq,
  'Администрирование'::text AS title, 'Организации в реестре'::text AS label, count(*)::text AS value FROM orgs
UNION ALL SELECT 'admin','organization-summary',o.seq,'Организации','Организация №' || o.seq,
  CASE WHEN p.status='active' THEN 'Активна' ELSE 'Неактивна' END
  FROM orgs o JOIN public."Organization" p ON p.id=o.id
UNION ALL SELECT 'inspector','dashboard',1,'Инспекции','Всего инспекций',count(*)::text
  FROM public."Inspection"
UNION ALL SELECT 'inspector','inspection-summary',o.seq,'Инспекции','Организация №' || o.seq,
  format('Всего: %s · черновики: %s · отправлено: %s · одобрено: %s · отклонено: %s',
    count(i.id), count(*) FILTER (WHERE i.status='draft'),
    count(*) FILTER (WHERE i.status='submitted'), count(*) FILTER (WHERE i.status='approved'),
    count(*) FILTER (WHERE i.status='rejected'))
  FROM orgs o LEFT JOIN public."Inspection" i ON i."organizationId"=o.id GROUP BY o.seq
UNION ALL SELECT 'control','dashboard',1,'Контрольный орган','Всего свидетельств',count(*)::text
  FROM public."Certificate"
UNION ALL SELECT 'control','registry-summary',o.seq,'Свидетельства','Организация №' || o.seq,
  format('Всего: %s · действуют: %s · не действуют: %s',
    count(c.id), count(*) FILTER (WHERE c.status='active' AND c."validUntil">=CURRENT_DATE),
    count(c.id)-count(*) FILTER (WHERE c.status='active' AND c."validUntil">=CURRENT_DATE))
  FROM orgs o LEFT JOIN public."Certificate" c ON c."organizationId"=o.id GROUP BY o.seq;
GRANT USAGE ON SCHEMA ersi_review TO ersi_reviewer_reader;
GRANT SELECT ON ersi_review.overview_v1 TO ersi_reviewer_reader;

-- Fail if installation defaults accidentally give the new role product
-- table access, executable privileged routines, or permanent DDL rights.
DO $$
DECLARE reader text := 'ersi_reviewer_reader';
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
        AND c.relkind IN ('r','p','v','m','f')
        AND c.oid <> 'ersi_review.overview_v1'::regclass
        AND (has_table_privilege(reader,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
          OR has_any_column_privilege(reader,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))
  ) OR EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE p.prosecdef AND (n.nspname !~ '^pg_' OR n.nspname='pg_catalog')
        AND has_schema_privilege(reader,n.oid,'USAGE') AND has_function_privilege(reader,p.oid,'EXECUTE')
        AND n.nspname NOT IN ('pg_catalog','information_schema')
  ) OR has_database_privilege(reader,current_database(),'CREATE')
    OR EXISTS (SELECT FROM pg_namespace n WHERE n.nspname !~ '^pg_'
      AND has_schema_privilege(reader,n.oid,'CREATE')) THEN
    RAISE EXCEPTION 'Reviewer grants exceed the approved read-only boundary';
  END IF;
END $$;
COMMIT;
