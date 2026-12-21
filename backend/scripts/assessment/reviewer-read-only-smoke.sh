#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${PG_BIN:?Point PG_BIN to a local PostgreSQL distribution}"
tmp="$(mktemp -d /tmp/ersi-reader-fixture.XXXXXXXX)"
trap '"$PG_BIN/pg_ctl" -D "$tmp/db" -m immediate stop >/dev/null 2>&1 || true; rm -rf -- "$tmp"' EXIT
"$PG_BIN/initdb" -D "$tmp/db" --auth-local=trust --auth-host=reject >"$tmp/init.log"
"$PG_BIN/pg_ctl" -D "$tmp/db" -l "$tmp/pg.log" -o "-h '' -k $tmp" -w start >/dev/null
export PGHOST="$tmp" PGDATABASE=postgres
psql="$PG_BIN/psql"
"$psql" -X -v ON_ERROR_STOP=1 -q <<'SQL'
CREATE TABLE public."Organization" (id text PRIMARY KEY, name text, status text, "createdAt" timestamp DEFAULT now());
CREATE TABLE public."Inspection" (id text PRIMARY KEY, "organizationId" text, status text, notes text);
CREATE TABLE public."Certificate" (id text PRIMARY KEY, "organizationId" text, status text, "validUntil" date, "pdfObjectKey" text);
CREATE TABLE public."User" (phone text);
CREATE TABLE public."Vehicle" (vin text);
CREATE TABLE public."BankInvoice" (amount numeric);
INSERT INTO public."Organization" (id,name,status) VALUES ('a','PERSONAL NAME FIXTURE','active'), ('b','PRIVATE ORG FIXTURE','active');
INSERT INTO public."Inspection" VALUES ('ia','a','submitted','PERSONAL NOTE FIXTURE'),('ib','b','approved','PERSONAL NOTE B');
INSERT INTO public."Certificate" VALUES ('ca','a','active',CURRENT_DATE+30,'PRIVATE OBJECT URL'),('cb','b','revoked',CURRENT_DATE+30,'PRIVATE OBJECT B');
SQL
"$psql" -Xq -f reviewer-read-only.sql
"$psql" -X -v ON_ERROR_STOP=1 -q -c 'ALTER ROLE ersi_reviewer_reader LOGIN'
run_reader() { PGUSER=ersi_reviewer_reader "$psql" -X -v ON_ERROR_STOP=1 -Atqc "$1"; }
for mode in admin inspector control; do
  rows="$(run_reader "SELECT label||' '||value FROM ersi_review.overview_v1 WHERE mode='$mode' AND resource <> 'dashboard' ORDER BY seq")"
  [ "$(printf '%s\n' "$rows" | wc -l | tr -d ' ')" = 2 ]
  ! printf '%s\n' "$rows" | grep -E 'FIXTURE|PRIVATE|NOTE|\bca\b|\bib\b'
done
[ "$(run_reader 'SHOW transaction_read_only')" = on ]
blocked=0
for table in Organization Inspection Certificate User Vehicle BankInvoice; do
  for sql in "SELECT * FROM public.\"$table\"" "DELETE FROM public.\"$table\" WHERE false"; do
    if run_reader "SET transaction_read_only=off; $sql" >"$tmp/deny" 2>&1; then
      printf '%s\n' 'Unexpected product table access'; exit 1
    fi
    grep -q 'permission denied' "$tmp/deny"
    blocked=$((blocked+1))
  done
done
[ "$(run_reader "SELECT has_table_privilege(current_user,'ersi_review.overview_v1','INSERT,UPDATE,DELETE,TRUNCATE')")" = f ]
for sql in 'DELETE FROM ersi_review.overview_v1 WHERE false' 'CREATE TABLE ersi_review.tmp (id int)'; do
  if run_reader "SET transaction_read_only=off; $sql" >"$tmp/deny" 2>&1; then
    printf '%s\n' 'Unexpected ability to mutate the projection'; exit 1
  fi
  grep -Eq 'permission denied|cannot delete from view' "$tmp/deny"
  blocked=$((blocked+1))
done
before="$("$psql" -XAtqc 'SELECT count(*) FROM public."Inspection"')"
[ "$before" = 2 ]
printf '3 modes, 2 of 2 organizations each; %d direct database access/write denials; 2 inspections unchanged.\n' "$blocked"
