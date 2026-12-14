#!/usr/bin/env bash
# Prueba de restauración: restaura en un PostgreSQL temporal y comprueba invariantes.
# Uso: AGE_IDENTITY=/ruta/clave-privada.txt scripts/restore-test.sh <copia.dump.age>
#      scripts/restore-test.sh --pitr ["<instante>"]    desde el repositorio pgBackRest (docs/backups.md)
# Ejecutar en una máquina de confianza (no tiene por qué ser el VPS). Nunca deja datos en disco.
#
# --pitr: lee los PGBACKREST_* de ENV_FILE (por defecto compose/.env); necesita Docker y llegar al S3.
#   PITR_CHECK_SQL   consulta adicional que se imprime (p. ej. buscar un dato borrado por error)
#   PITR_TMPFS_SIZE  memoria para la base restaurada (por defecto 2g)
#   PITR_DOCKER_ARGS argumentos extra para `docker run` (solo para ensayos: red, CA propia)
set -euo pipefail

USAGE="Uso: restore-test.sh <copia.dump.age> | restore-test.sh --pitr [\"<instante>\"]"
NAME="autoqr-restore-test-$$"
trap 'docker rm -f "$NAME" >/dev/null 2>&1 || true' EXIT

restore_dump() {
  IDENTITY="${AGE_IDENTITY:?Define AGE_IDENTITY con la clave privada age}"
  docker run -d --name "$NAME" -e POSTGRES_PASSWORD=restore-test postgres:17-alpine >/dev/null
  for _ in $(seq 1 30); do
    docker exec "$NAME" pg_isready -U postgres >/dev/null 2>&1 && break
    sleep 1
  done

  # Rol que la copia referencia en sus GRANT. El restore se hace como superusuario (RLS forzada).
  docker exec "$NAME" psql -U postgres -v ON_ERROR_STOP=1 \
    -c "CREATE ROLE autoqr_app NOLOGIN" -c "CREATE DATABASE autoqr" >/dev/null

  age -d -i "$IDENTITY" "$BACKUP" | docker exec -i "$NAME" pg_restore -U postgres -d autoqr --no-owner --exit-on-error
}

restore_pitr() {
  local env_file="${ENV_FILE:-$(dirname "$0")/../compose/.env}" image=valeqr-postgres:17-pgbackrest name value
  [ -f "$env_file" ] || { echo "Falta $env_file (define ENV_FILE)" >&2; exit 1; }
  set -a
  # shellcheck source=/dev/null
  . "$env_file"
  set +a
  docker build -q -t "$image" "$(dirname "$0")/../compose/postgres" >/dev/null

  # Las claves pasan por el entorno (-e NOMBRE), no por la línea de órdenes.
  export PGBACKREST_STANZA=autoqr PGBACKREST_PG1_PATH=/var/lib/postgresql/data PGBACKREST_REPO1_TYPE=s3
  export PGBACKREST_REPO1_PATH="${PGBACKREST_REPO_PATH:-/autoqr}"
  export PGBACKREST_REPO1_S3_ENDPOINT="${PGBACKREST_S3_ENDPOINT:?}" PGBACKREST_REPO1_S3_REGION="${PGBACKREST_S3_REGION:?}"
  export PGBACKREST_REPO1_S3_BUCKET="${PGBACKREST_S3_BUCKET:?}" PGBACKREST_REPO1_S3_KEY="${PGBACKREST_S3_KEY:?}"
  export PGBACKREST_REPO1_S3_KEY_SECRET="${PGBACKREST_S3_KEY_SECRET:?}"
  export PGBACKREST_REPO1_S3_URI_STYLE="${PGBACKREST_S3_URI_STYLE:-host}"
  export PGBACKREST_REPO1_STORAGE_PORT="${PGBACKREST_S3_PORT:-443}"
  export PGBACKREST_REPO1_CIPHER_TYPE=aes-256-cbc PGBACKREST_REPO1_CIPHER_PASS="${PGBACKREST_CIPHER_PASS:?}"
  export PGBACKREST_LOG_LEVEL_FILE=off
  local args=()
  for name in STANZA PG1_PATH REPO1_TYPE REPO1_PATH REPO1_S3_ENDPOINT REPO1_S3_REGION REPO1_S3_BUCKET REPO1_S3_KEY \
    REPO1_S3_KEY_SECRET REPO1_S3_URI_STYLE REPO1_STORAGE_PORT REPO1_CIPHER_TYPE REPO1_CIPHER_PASS LOG_LEVEL_FILE; do
    args+=(-e "PGBACKREST_$name")
  done
  value=()
  [ -z "$TARGET" ] || value=(--type=time "--target=$TARGET" --target-action=promote)
  # shellcheck disable=SC2206
  local extra=(${PITR_DOCKER_ARGS:-})

  # La base restaurada vive en memoria y NO archiva: no puede escribir en el repositorio.
  # shellcheck disable=SC2016
  docker run -d --name "$NAME" "${args[@]}" "${extra[@]}" --user postgres \
    --tmpfs "/var/lib/postgresql/data:uid=70,gid=70,mode=0700,size=${PITR_TMPFS_SIZE:-2g}" \
    --entrypoint sh "$image" -c \
    'pgbackrest --log-level-console=warn "$@" restore && exec postgres -c archive_mode=off -c listen_addresses=' \
    sh "${value[@]}" >/dev/null

  for _ in $(seq 1 1800); do
    [ "$(docker exec "$NAME" psql -U postgres -Atc 'SELECT pg_is_in_recovery()' 2>/dev/null || true)" = f ] && return
    if [ "$(docker inspect -f '{{.State.Running}}' "$NAME")" != true ]; then
      docker logs "$NAME" >&2
      echo "!! La restauración ha fallado (¿instante anterior a la primera copia o posterior al último WAL?)" >&2
      exit 1
    fi
    sleep 1
  done
  echo "!! La recuperación no ha terminado a tiempo" >&2
  exit 1
}

if [ "${1:-}" = --pitr ]; then
  TARGET="${2:-}"
  restore_pitr
else
  BACKUP="${1:?$USAGE}"
  restore_dump
fi

q() { docker exec "$NAME" psql -U postgres -d autoqr -Atc "$1"; }
fail() { echo "!! Comprobación fallida: $1" >&2; exit 1; }

echo ">> Invariantes"
[ "$(q "SELECT count(*) FROM schema_migrations")" -ge 1 ] || fail "sin migraciones registradas"
[ "$(q "SELECT count(*) FROM pg_trigger WHERE tgname LIKE '%_append_only'")" -eq 4 ] || fail "faltan triggers append-only"
[ "$(q "SELECT count(*) FROM pg_class WHERE relrowsecurity AND relforcerowsecurity AND relkind='r' AND relnamespace='public'::regnamespace")" -ge 15 ] || fail "RLS no forzada en todas las tablas"
[ "$(q "SELECT count(*) FROM redemptions WHERE employee_id = client_id")" -eq 0 ] || fail "hay auto-canjes"
[ "$(q "SELECT count(*) FROM tickets t WHERE t.status='redeemed' AND NOT EXISTS (SELECT 1 FROM redemptions r WHERE r.ticket_id=t.id)")" -eq 0 ] || fail "tickets canjeados sin registro de canje"

echo ">> Recuento"
q "SELECT 'users', count(*) FROM users UNION ALL SELECT 'organizations', count(*) FROM organizations UNION ALL SELECT 'tickets', count(*) FROM tickets UNION ALL SELECT 'redemptions', count(*) FROM redemptions"
[ -z "${PITR_CHECK_SQL:-}" ] || { echo ">> Comprobación adicional"; q "$PITR_CHECK_SQL"; }
echo ">> Restauración verificada"
