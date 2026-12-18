#!/usr/bin/env bash
# Despliega una versión del API: pull -> migraciones -> arranque -> comprobación.
# Uso: scripts/deploy.sh <tag> [prod|staging]   (por defecto, prod)
# Se ejecuta en el VPS, en la raíz del repositorio valeQR-infra, con el .env del entorno ya presente.
# DEPLOY_SKIP_PULL=1 usa las imágenes locales (solo para ensayos fuera del VPS).
set -euo pipefail

TAG="${1:?Uso: deploy.sh <tag> [prod|staging] (p. ej. sha-1a2b3c4 o v0.1.0)}"
ENVIRONMENT="${2:-prod}"
cd "$(dirname "$0")/.."
# shellcheck source=scripts/env.sh
. scripts/env.sh
select_env "$ENVIRONMENT"
[ -f "$ENV_FILE" ] || { echo "Falta $ENV_FILE" >&2; exit 1; }
mkdir -p "$STATE_DIR"

set_tag() { # actualiza API_TAG en el .env del entorno
  if grep -q '^API_TAG=' "$ENV_FILE"; then
    sed -i "s|^API_TAG=.*|API_TAG=$1|" "$ENV_FILE"
  else
    echo "API_TAG=$1" >>"$ENV_FILE"
  fi
}

current="$(grep '^API_TAG=' "$ENV_FILE" | cut -d= -f2- || true)"
[ -n "$current" ] && echo "$current" >"$STATE_DIR/previous_tag"

set_tag "$TAG"
ensure_networks
if [ -z "${DEPLOY_SKIP_PULL:-}" ]; then
  echo ">> Descargando imágenes ($TAG)"
  "${COMPOSE[@]}" pull api worker migrate
fi

echo ">> Arrancando PostgreSQL ($ENVIRONMENT)"
"${COMPOSE[@]}" build postgres
# Con archivado WAL, el relé hacia el S3 tiene que estar antes que PostgreSQL (staging nunca archiva).
if [ "$ENVIRONMENT" = prod ] && grep -Eq "^PG_ARCHIVE_MODE=['\"]?on['\"]?$" "$ENV_FILE"; then
  "${COMPOSE[@]}" up -d s3-relay
fi
"${COMPOSE[@]}" up -d postgres

echo ">> Migraciones"
"${COMPOSE[@]}" --profile tools run --rm migrate

echo ">> Arrancando API y worker"
"${COMPOSE[@]}" up -d --remove-orphans api worker

echo ">> Proxy (Caddy)"
if [ -f compose/edge/.env ]; then
  scripts/edge.sh
else
  echo "!! Falta compose/edge/.env: la API queda sin publicar. Ver docs/deploy.md" >&2
fi

# Comprueba el camino de la web a la API (/v1 a través de Caddy). Solo avisa: en el primer despliegue puede
# faltar el DNS o el certificado, y un rollback no lo arreglaría. -k: se prueba el enrutado, no el certificado.
check_public() {
  local domain
  domain="$(grep "^${DOMAIN_VAR}=" compose/edge/.env 2>/dev/null | cut -d= -f2- || true)"
  [ -n "$domain" ] || { echo "!! Sin ${DOMAIN_VAR} en compose/edge/.env: no se comprueba la web" >&2; return; }
  # Un dominio con `http://` (pruebas por IP, sin TLS) se comprueba por el 80; sin esquema, por el 443.
  local url port="443"
  case "$domain" in
    http://*) url="$domain"; domain="${domain#http://}"; port=80 ;;
    *) url="https://$domain" ;;
  esac
  for _ in $(seq 1 10); do
    if curl -fsSk --max-time 5 --resolve "$domain:$port:127.0.0.1" "$url/v1/app-config" >/dev/null 2>&1; then
      echo ">> OK: $url/v1 responde"
      return
    fi
    sleep 2
  done
  echo "!! $url/v1/app-config no responde a través de Caddy (DNS, certificado o proxy)" >&2
}

echo ">> Comprobando salud"
for _ in $(seq 1 30); do
  status="$("${COMPOSE[@]}" ps --format '{{.Health}}' api 2>/dev/null || true)"
  # El worker no tiene healthcheck: basta con que siga en ejecución.
  worker_state="$("${COMPOSE[@]}" ps --format '{{.State}}' worker 2>/dev/null || true)"
  if [ "$status" = "healthy" ] && [ "$worker_state" = "running" ]; then
    check_public
    echo ">> OK: $TAG desplegado en $ENVIRONMENT"
    echo "$TAG" >"$STATE_DIR/deployed_tag"
    exit 0
  fi
  sleep 2
done

echo "!! La API o el worker no están sanos tras el despliegue de $TAG ($ENVIRONMENT)" >&2
"${COMPOSE[@]}" logs --tail 50 api worker >&2
echo "!! Rollback: scripts/rollback.sh $ENVIRONMENT" >&2
exit 1
