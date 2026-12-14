# shellcheck shell=bash
# Común a los scripts de despliegue (se carga con `source` desde la raíz del repo).

# Uso: select_env prod|staging  ->  define ENV_FILE, STATE_DIR, COMPOSE y DOMAIN_VAR.
# shellcheck disable=SC2034
select_env() {
  case "$1" in
    prod)
      ENV_FILE=compose/.env
      STATE_DIR=.deploy
      DOMAIN_VAR=APP_DOMAIN
      COMPOSE=(docker compose --project-directory compose --env-file "$ENV_FILE" -f compose/docker-compose.yml)
      ;;
    staging)
      ENV_FILE=compose/staging/.env
      STATE_DIR=.deploy/staging
      DOMAIN_VAR=STAGING_APP_DOMAIN
      COMPOSE=(docker compose --project-directory compose --env-file "$ENV_FILE" -p autoqr-staging
        -f compose/docker-compose.yml -f compose/staging/override.yml)
      ;;
    *)
      echo "Entorno no válido: $1 (prod o staging)" >&2
      exit 1
      ;;
  esac
}

# Lee una variable de $ENV_FILE sin ejecutarlo (quita las comillas que la envuelvan). Vacía si no está.
env_var() { grep "^$1=" "$ENV_FILE" | tail -1 | cut -d= -f2- | sed "s/^['\"]//; s/['\"]$//" || true; }

# Redes compartidas entre Caddy (compose/edge) y cada API. Idempotente.
ensure_networks() {
  local net
  for net in autoqr-proxy-prod autoqr-proxy-staging; do
    docker network inspect "$net" >/dev/null 2>&1 || docker network create "$net" >/dev/null
  done
}
