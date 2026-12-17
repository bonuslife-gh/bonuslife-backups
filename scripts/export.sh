#!/usr/bin/env bash
# Exporta el schema public de DATABASE_URL a <dir>: bonuslife.dump (para restaurar), schema.sql, un CSV por tabla
# y counts.tsv. Todo sale de la misma foto de la base (snapshot exportado). No imprime datos: sólo cuántas tablas.
set -euo pipefail

OUT=${1:?uso: export.sh <carpeta> (base en DATABASE_URL)}
: "${DATABASE_URL:?falta DATABASE_URL}"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
export OUT DATABASE_URL
rm -f "$OUT/dump.failed"

psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -X -v out="$OUT" <<'SQL'
BEGIN ISOLATION LEVEL REPEATABLE READ, READ ONLY;
SELECT pg_export_snapshot() AS snap \gset
\setenv BACKUP_SNAPSHOT :snap
\! pg_dump "$DATABASE_URL" --snapshot="$BACKUP_SNAPSHOT" --format=custom --schema=public --no-owner --no-privileges --file="$OUT/bonuslife.dump" || touch "$OUT/dump.failed"
\! pg_dump "$DATABASE_URL" --snapshot="$BACKUP_SNAPSHOT" --schema-only --schema=public --no-owner --no-privileges --file="$OUT/schema.sql" || touch "$OUT/dump.failed"
\pset tuples_only on
\pset format unaligned
SELECT format('\copy public.%I TO %L WITH CSV HEADER', tablename, :'out' || '/' || tablename || '.csv')
FROM pg_tables WHERE schemaname = 'public'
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
