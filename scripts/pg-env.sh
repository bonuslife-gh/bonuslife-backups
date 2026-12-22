#!/usr/bin/env bash
# Pasa una URL de Postgres a las variables PG*: la contraseña nunca viaja como argumento de un proceso.
# Una base remota se conecta siempre con sslmode=verify-full y la CA del repo, diga lo que diga la URL.
PG_ENV_CA="$(cd "$(dirname "${BASH_SOURCE[0]}")/../certs" && pwd)/supabase-ca.txt"

pg_env() {
  local assignments
  assignments=$(PG_ENV_URL=$1 PG_ENV_CA=$PG_ENV_CA python3 -I - << 'PY'
import os, shlex, sys
from urllib.parse import parse_qs, unquote, urlsplit

try:
    url = urlsplit(os.environ['PG_ENV_URL'])
    port = url.port or 5432
except ValueError:
    sys.exit('La URL de la base es inválida: la contraseña tiene que ir codificada (no se muestra).')
values = {
    'PGHOST': url.hostname or '',
    'PGPORT': str(port),
    'PGUSER': unquote(url.username or ''),
    'PGPASSWORD': unquote(url.password or ''),
    'PGDATABASE': unquote(url.path[1:]),
    'PGCONNECT_TIMEOUT': parse_qs(url.query).get('connect_timeout', ['30'])[0],
}
if url.hostname in ('localhost', '127.0.0.1', '::1'):
    values['PGSSLMODE'] = 'prefer'
else:
    values['PGSSLMODE'] = 'verify-full'
    values['PGSSLROOTCERT'] = os.environ['PG_ENV_CA']
for name, value in values.items():
    print(f'export {name}={shlex.quote(value)}')
PY
  ) || return 1
  eval "$assignments"
}
