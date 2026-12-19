#!/usr/bin/env bash
# Arranca el proxy público (Caddy) o le hace releer el Caddyfile sin cortes. Uso: scripts/edge.sh
# Requiere compose/edge/.env. Lo llama deploy.sh tras cada despliegue.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/env.sh
. scripts/env.sh

[ -f compose/edge/.env ] || { echo "Falta compose/edge/.env (ver compose/edge/env.example)" >&2; exit 1; }
COMPOSE=(docker compose --project-directory compose/edge -f compose/edge/docker-compose.yml)

ensure_networks
[ -n "${DEPLOY_SKIP_PULL:-}" ] || "${COMPOSE[@]}" pull caddy
"${COMPOSE[@]}" up -d caddy

# Recién creado, Caddy tarda un instante en aceptar la recarga. Si la configuración no es válida, sigue la anterior.
for attempt in $(seq 1 5); do
  if "${COMPOSE[@]}" exec -T caddy caddy reload --config /etc/caddy/Caddyfile; then
    echo ">> Caddy en marcha con la configuración actual"
    exit 0
  fi
  [ "$attempt" -eq 5 ] || sleep 2
done
echo "!! Caddy no ha cargado la configuración; revisar 'docker compose -p autoqr-edge logs caddy'" >&2
exit 1
