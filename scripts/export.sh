#!/usr/bin/env bash
# Exporta el schema public de DATABASE_URL a <dir>: bonuslife.dump (para restaurar), schema.sql, un CSV por tabla
# y counts.tsv. En los CSV, un texto que una planilla tomaría como fórmula lleva un apóstrofo adelante. Todo sale de la misma foto de la base (snapshot exportado). No imprime datos: sólo cuántas tablas.
set -euo pipefail

OUT=${1:?uso: export.sh <carpeta> (base en DATABASE_URL)}
: "${DATABASE_URL:?falta DATABASE_URL}"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
export OUT
# shellcheck source=pg-env.sh
. "$(dirname "${BASH_SOURCE[0]}")/pg-env.sh"
pg_env "$DATABASE_URL"
unset DATABASE_URL
rm -f "$OUT/dump.failed"

psql -v ON_ERROR_STOP=1 -q -X -v out="$OUT" <<'SQL'
BEGIN ISOLATION LEVEL REPEATABLE READ, READ ONLY;
SELECT pg_export_snapshot() AS snap \gset
\setenv BACKUP_SNAPSHOT :snap
\! pg_dump --snapshot="$BACKUP_SNAPSHOT" --format=custom --schema=public --no-owner --no-privileges --file="$OUT/bonuslife.dump" || touch "$OUT/dump.failed"
\! pg_dump --snapshot="$BACKUP_SNAPSHOT" --schema-only --schema=public --no-owner --no-privileges --file="$OUT/schema.sql" || touch "$OUT/dump.failed"
\pset tuples_only on
\pset format unaligned
SELECT format('\copy (SELECT %s FROM public.%I) TO %L WITH CSV HEADER', string_agg(
  CASE WHEN data_type IN ('text', 'character varying', 'character') THEN format(
    'CASE WHEN left(%1$I, 1) IN (''='', ''+'', ''-'', ''@'', chr(9), chr(10), chr(13)) THEN chr(39) || %1$I ELSE %1$I END AS %1$I',
    column_name) ELSE format('%I', column_name) END, ', ' ORDER BY ordinal_position),
  table_name, :'out' || '/' || table_name || '.csv')
FROM information_schema.columns JOIN pg_tables ON schemaname = table_schema AND tablename = table_name
WHERE table_schema = 'public' AND is_generated = 'NEVER' GROUP BY table_name
UNION ALL
SELECT format('\copy (%s) TO %L', string_agg(
  format('SELECT %L, count(*) FROM public.%I', tablename, tablename), ' UNION ALL ' ORDER BY tablename),
  :'out' || '/counts.tsv')
FROM pg_tables WHERE schemaname = 'public' \g :out/copy.psql
\i :out/copy.psql
COMMIT;
SQL

rm -f "$OUT/copy.psql"
if [ -e "$OUT/dump.failed" ]; then
  echo "pg_dump falló: no hay backup." >&2
  exit 1
fi
echo "Tablas exportadas: $(wc -l < "$OUT/counts.tsv")"
