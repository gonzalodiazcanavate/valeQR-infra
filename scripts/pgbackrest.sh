#!/usr/bin/env bash
# Archivado WAL y PITR de producción (pgBackRest). Se ejecuta en el VPS, con compose/.env. Ver docs/backups.md.
# Uso: scripts/pgbackrest.sh init                    crea el repositorio y comprueba el archivado
#      scripts/pgbackrest.sh backup [full|diff|incr] copia base (por defecto, diff)
#      scripts/pgbackrest.sh check                   comprueba que el WAL llega al repositorio (cron)
#      scripts/pgbackrest.sh info                    copias y rango de WAL disponibles
#      scripts/pgbackrest.sh restore ["<instante>"]  DESTRUCTIVO: restaura la BD de producción
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/env.sh
. scripts/env.sh
select_env prod

var() { grep "^$1=" "$ENV_FILE" | tail -1 | cut -d= -f2- | sed "s/^['\"]//; s/['\"]$//" || true; }
die() { echo "!! $1" >&2; exit 1; }
[ -f "$ENV_FILE" ] || die "Falta $ENV_FILE"
[ "$(var PG_ARCHIVE_MODE)" = on ] || die "El archivado está desactivado (PG_ARCHIVE_MODE=on en $ENV_FILE)"
for v in ENDPOINT REGION BUCKET KEY KEY_SECRET; do
  [ -n "$(var "PGBACKREST_S3_$v")" ] || die "Falta PGBACKREST_S3_$v en $ENV_FILE"
done
[ -n "$(var PGBACKREST_CIPHER_PASS)" ] || die "Falta PGBACKREST_CIPHER_PASS en $ENV_FILE"

pgbr() { "${COMPOSE[@]}" exec -T -u postgres postgres pgbackrest --log-level-console=info "$@"; }
sql() { "${COMPOSE[@]}" exec -T postgres psql -U postgres -Atc "$1"; }
up() {
  "${COMPOSE[@]}" build postgres
  "${COMPOSE[@]}" up -d s3-relay
  "${COMPOSE[@]}" up -d --wait postgres
}

case "${1:-}" in
  init)
    up
    pgbr stanza-create
    pgbr check
    echo ">> Repositorio listo. Falta la primera copia: scripts/pgbackrest.sh backup full"
    ;;
  backup)
    type="${2:-diff}"
    case "$type" in full | diff | incr) ;; *) die "Tipo no válido: $type (full, diff o incr)" ;; esac
    pgbr --type="$type" backup
    ;;
  check)
    # Fuerza un cambio de segmento y espera a verlo en el repositorio.
    pgbr check
    url="$(var PGBACKREST_PING_URL)"
    [ -z "$url" ] || curl -fsS -m 10 --retry 3 "$url" >/dev/null || true
    echo ">> OK: el WAL llega al repositorio"
    ;;
  info)
    pgbr info
    sql "SELECT 'último WAL archivado: ' || coalesce(last_archived_wal || ' (' || last_archived_time || ')', 'ninguno')
         || E'\nfallos de archivado: ' || failed_count || coalesce(', último ' || last_failed_time, '') FROM pg_stat_archiver"
    ;;
  restore)
    target="${2:-}"
    project=autoqr
    volume="${project}_pgdata"
    saved="${volume}-antes-$(date -u +%Y%m%dT%H%M%SZ)"
    echo "Se va a SUSTITUIR la base de datos de PRODUCCIÓN por la del repositorio."
    echo "Instante: ${target:-el último WAL archivado}. La API y el worker quedan parados."
    read -r -p "Escribe RESTAURAR para continuar: " answer
    [ "$answer" = RESTAURAR ] || die "Cancelado"
    "${COMPOSE[@]}" build postgres
    "${COMPOSE[@]}" stop api worker postgres
    "${COMPOSE[@]}" up -d s3-relay
    if docker volume inspect "$volume" >/dev/null 2>&1; then # en un VPS nuevo aún no existe
      echo ">> Guardando el estado actual en el volumen $saved"
      docker run --rm -v "$volume:/from:ro" -v "$saved:/to" --entrypoint cp valeqr-postgres:17-pgbackrest -a /from/. /to/
    else
      saved=
    fi
    args=(--delta restore)
    [ -z "$target" ] || args=(--delta --type=time "--target=$target" --target-action=promote restore)
    "${COMPOSE[@]}" run --rm --no-deps -T -u postgres --entrypoint pgbackrest postgres --log-level-console=info "${args[@]}"
    echo ">> Recuperando (reproduce el WAL)"
    "${COMPOSE[@]}" up -d postgres
    for _ in $(seq 1 1800); do
      [ "$(sql 'SELECT pg_is_in_recovery()' 2>/dev/null || true)" = f ] && break
      [ "$("${COMPOSE[@]}" ps --format '{{.State}}' postgres)" = running ] ||
        die "PostgreSQL se ha parado; ver sus logs. Volumen con el estado anterior: ${saved:-no había}"
      sleep 2
    done
    [ "$(sql 'SELECT pg_is_in_recovery()')" = f ] || die "La recuperación no ha terminado; ver los logs de postgres"
    echo ">> Base de datos restaurada. Comprueba los datos y sigue el runbook (docs/backups.md):"
    echo "   scripts/deploy.sh <tag> (migraciones y arranque) y scripts/pgbackrest.sh backup full"
    [ -z "$saved" ] || echo "   Cuando esté todo verificado: docker volume rm $saved"
    ;;
  *)
    sed -n '3,7p' "$0" >&2
    exit 1
    ;;
esac
