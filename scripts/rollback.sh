#!/usr/bin/env bash
# Vuelve a la versión anterior del API. Las migraciones deben ser expand/contract (compatibles hacia atrás),
# por eso no se revierten. Uso: scripts/rollback.sh [prod|staging]
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/env.sh
. scripts/env.sh
ENVIRONMENT="${1:-prod}"
select_env "$ENVIRONMENT"

previous="$(cat "$STATE_DIR/previous_tag" 2>/dev/null || true)"
[ -n "$previous" ] || { echo "No hay versión anterior registrada ($ENVIRONMENT)" >&2; exit 1; }
echo ">> Rollback de $ENVIRONMENT a $previous"
exec scripts/deploy.sh "$previous" "$ENVIRONMENT"
