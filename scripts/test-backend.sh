#!/usr/bin/env bash
# Runs the backend tests against a throwaway local PostgreSQL database.
# Usage: PGHOST=... PGPORT=... PGUSER=postgres scripts/test-backend.sh
set -euo pipefail
cd "$(dirname "$0")/../supabase"
DB="${TEST_DB:-chorescore_test}"
psql -v ON_ERROR_STOP=1 -q -d postgres -c "drop database if exists $DB" -c "create database $DB"
psql -v ON_ERROR_STOP=1 -q -d "$DB" -f tests/00_local_supabase_shim.sql
for f in migrations/*.sql; do psql -v ON_ERROR_STOP=1 -q -d "$DB" -f "$f"; done
psql -v ON_ERROR_STOP=1 -q -d "$DB" -f tests/10_core_loop_test.sql
bash tests/20_concurrency_test.sh "$DB"
