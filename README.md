# bonuslife-backups

Repositorio **público** dedicado solo a los backups de bonus.life (esquema de
`work/backup-scripts/` y `supabase-backups-guia.docx`, igual que prestigiobb y phonecenterbb).

- Es público para tener minutos ilimitados de GitHub Actions.
- Lo único público es este workflow. **Los datos nunca se guardan en el repo**: van directo a un
  bucket **privado** de Backblaze B2.
- Las credenciales viven en *GitHub Secrets*. GitHub las enmascara en los logs y nunca las expone.
- El workflow no imprime datos en los logs: solo la cantidad de tablas y archivos.

## Hoy: keep-alive de staging (activo desde el 11/11/2026)

Repo: https://github.com/bonuslife-gh/bonuslife-backups. El workflow `.github/workflows/keep-alive.yml` (fuente
versionada acá, en `ops/bonuslife-backups/`, con su test de arquitectura) corre todos los días a las 03:00 UTC y se
puede disparar a mano:

1. Escribe un latido en la tabla `heartbeats` de `bonuslife-staging` (y borra los de más de 30 días) con el rol
   `bonuslife_keepalive`, cuyo único permiso es esa tabla (`docs/plataforma/base-de-datos.md`). El plan Free de
   Supabase pausa el proyecto a los 7 días sin actividad y un `SELECT 1` no cuenta como actividad.
2. Pide `/api/salud` a la app de staging con `SALUD_TOKEN` y exige `"db":"ok"` (Vercel + base con el rol de la app).
3. Deja un commit de latido (`latido.txt`): GitHub desactiva los cron de un repo público tras 60 días sin commits.

Secrets: `STAGING_URL` y `SALUD_TOKEN` (los mismos de la CI de la app) y `STAGING_KEEPALIVE_URL` = pooler en modo sesión (puerto 5432), usuario `bonuslife_keepalive.<ref>`,
sin `sslmode`: [scripts/pg-env.sh](scripts/pg-env.sh) fuerza `verify-full` con la CA de Supabase
([certs/supabase-ca.txt](certs/supabase-ca.txt), vence el 26/04/2031) y pasa la contraseña por variable de entorno, nunca como argumento.
La contraseña vive en `.env.supabase` del dev (`BONUSLIFE_KEEPALIVE_PASSWORD_STAGING`).

## Backup diario (activo desde el 17/12/2026, P12-11)

`.github/workflows/daily-backup.yml` corre todos los días a las 03:30 UTC (00:30 de Argentina, después del keep-alive)
y se puede disparar a mano. Usa los scripts de `scripts/` (fuente versionada en `ops/bonuslife-backups/` de la app,
con su test de integración contra `db-test`):

1. [scripts/export.sh](scripts/export.sh) abre una transacción `REPEATABLE READ, READ ONLY`, exporta su foto (`pg_export_snapshot`) y
   desde esa misma foto saca `bonuslife.dump` (`pg_dump --format=custom`, para restaurar), `schema.sql`, un CSV por
   tabla (para mirar en una planilla: un texto que empieza con `=`, `+`, `-`, `@`, tab o salto de línea lleva un apóstrofo adelante para que no se ejecute como fórmula; para restaurar se usa siempre el dump) y `counts.tsv` (filas por tabla).
2. Sube todo a `B2_BUCKET_NAME/AAAA-MM-DD/` y comprueba que los archivos quedaron en el bucket.
3. [scripts/verify-restore.sh](scripts/verify-restore.sh) restaura el dump en un Postgres 17 vacío del runner y compara las filas de cada tabla
   con `counts.tsv`. Si algo no coincide, el workflow falla y nombra sólo las tablas.

El log nunca muestra datos ni cantidades de filas: sólo cuántas tablas y cuántos archivos.

**Credencial**: `SUPABASE_DB_URL` usa el rol `bonuslife_backup` (sólo `SELECT`, `BYPASSRLS` porque las tablas tienen
RLS sin políticas; migración `0016_rol_backup`), nunca la credencial de la app ni la del dueño del schema. Pooler en
modo sesión (puerto 5432), usuario `bonuslife_backup.<ref>`, con la misma verificación de certificado. La contraseña vive en `.env.supabase`
del dev (`BONUSLIFE_BACKUP_PASSWORD_STAGING`) y se fija con
`ROLE_PASSWORD=… scripts/db/role-login.sh bonuslife_backup`. Al salir a producción (P17-2) sólo cambia la base de
origen.

## Bucket de Backblaze B2

- Bucket **privado** `bonuslife-backups` en la cuenta de bonus.life, cifrado SSE-B2 (gratis), sin Object Lock.
- *Application Key* **restringida a ese bucket** (lectura y escritura). B2 la muestra una sola vez y no se guarda en
  ningún otro lado: si se pierde, se genera otra y se actualizan los secrets.
- Retención con *Lifecycle Settings* según el plan de mantenimiento vigente (hoy 7 días: oculta a los 7 y borra al
  día siguiente):

  | Plan | Retención |
  |---|---|
  | Sin plan | 7 días |
  | Esencial | 30 días |
  | Crecimiento | 90 días |
  | Premium | 365 días |

Secrets del repo: `SUPABASE_DB_URL`, `B2_KEY_ID`, `B2_APP_KEY`, `B2_ENDPOINT` (`s3.<región>.backblazeb2.com`) y
`B2_BUCKET_NAME`.

## Vencimientos de pedidos (respaldo)

`.github/workflows/expire-orders.yml` llama cada 5 min a `POST $STAGING_URL/api/pedidos/vencimientos` con
`Authorization: Bearer $CRON_SECRET` (COM-14 de [compra-y-cobro](../../docs/compra-y-cobro/README.md)). Vive acá porque
el repo es público y sus minutos de Actions no se cobran (en el privado serían ~8.600 min por mes). No toca la base
directo ni imprime el secreto. Secrets: `STAGING_URL` (el mismo del keep-alive) y `CRON_SECRET`, igual al de Vercel.
GitHub no garantiza la frecuencia (corre cada 2 a 9 h): el reloj principal es `pg_cron` en Supabase
(`scripts/db/expiry-cron.sh` de la app) y este workflow queda de respaldo.

## Restaurar un backup

1. Descargar `bonuslife.dump` y `counts.tsv` de la carpeta del día desde la web de B2 (con la cuenta de bonus.life).
2. Crear una base **vacía** (el script se niega a restaurar encima de una base con tablas).
3. `RESTORE_URL=<url de la base vacía> bash scripts/verify-restore.sh <carpeta>`: crea el esquema `extensions`
   (`unaccent`, `pg_trgm`) y los roles que nombra el dump, restaura y compara las filas de cada tabla.
4. Fijar las contraseñas de los roles con `scripts/db/role-login.sh` (repo de la app), apuntar la app a la base nueva y
   entrar al sistema con un usuario admin.
