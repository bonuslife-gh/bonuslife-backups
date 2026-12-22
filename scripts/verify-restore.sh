#!/usr/bin/env bash
# Restaura <dir>/bonuslife.dump en RESTORE_URL (una base vacía) y compara las filas de cada tabla con counts.tsv.
# No imprime datos ni cantidades: sólo "OK" o los nombres de las tablas que no coinciden.
set -euo pipefail

DIR=${1:?uso: verify-restore.sh <carpeta> (base vacía en RESTORE_URL)}
: "${RESTORE_URL:?falta RESTORE_URL}"
# shellcheck source=pg-env.sh
. "$(dirname "${BASH_SOURCE[0]}")/pg-env.sh"
pg_env "$RESTORE_URL"
unset RESTORE_URL

TABLES=$(psql -At -X -c "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'")
if [ "$TABLES" != "0" ]; then
  echo "RESTORE_URL tiene que ser una base vacía: no se restaura encima de datos." >&2
  exit 1
fi

psql -v ON_ERROR_STOP=1 -q -X <<'SQL'
DROP SCHEMA IF EXISTS public;
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS unaccent WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA extensions;
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['bonuslife_app', 'bonuslife_keepalive', 'bonuslife_backup'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('CREATE ROLE %I NOLOGIN', r);
    END IF;
  END LOOP;
END
$$;
SQL

if ! pg_restore --dbname="$PGDATABASE" --no-owner --no-privileges --exit-on-error "$DIR/bonuslife.dump" 2>/dev/null; then
  echo "pg_restore falló (el detalle no se muestra: puede contener datos)." >&2
  exit 1
fi

DIFFERENT=()
TOTAL=0
while IFS=$'\t' read -r TABLE EXPECTED; do
  TOTAL=$((TOTAL + 1))
  ACTUAL=$(echo 'SELECT count(*) FROM public.:"t";' | psql -At -X -v t="$TABLE" 2>/dev/null || echo x)
  [ "$ACTUAL" = "$EXPECTED" ] || DIFFERENT+=("$TABLE")
done < "$DIR/counts.tsv"

if [ "${#DIFFERENT[@]}" -gt 0 ]; then
  echo "La restauración no coincide en: ${DIFFERENT[*]}" >&2
  exit 1
fi
echo "Restauración OK: $TOTAL tablas con las mismas filas"
