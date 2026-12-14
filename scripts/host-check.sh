#!/usr/bin/env bash
# Comprueba lo que no se ve por HTTP desde fuera (disco, contenedores, worker) y, solo si todo va bien, envía el
# latido HOST_PING_URL: el aviso lo da el monitor al dejar de recibirlo. Se ejecuta en el VPS (cron). Ver docs/monitoring.md
# Uso: scripts/host-check.sh [prod|staging]   (por defecto, prod)
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/env.sh
. scripts/env.sh
select_env "${1:-prod}"
[ -f "$ENV_FILE" ] || { echo "!! Falta $ENV_FILE" >&2; exit 1; }

max="$(env_var DISK_MAX_PERCENT)"
max="${max:-80}"
[[ "$max" =~ ^[1-9][0-9]?$ ]] || { echo "!! DISK_MAX_PERCENT no válido: $max (1-99)" >&2; exit 1; }
problems=()

# Raíz del sistema y datos de Docker (volúmenes: BD y WAL sin archivar), que pueden estar en otro disco.
data_root="$(docker info --format '{{.DockerRootDir}}' 2>/dev/null || true)"
for path in / "$data_root"; do
  # Con Docker Desktop (ensayos) la carpeta está dentro de su máquina virtual y no se puede medir desde aquí.
  [ -d "$path" ] || continue
  used="$(df -P "$path" | awk 'NR == 2 { sub("%", "", $5); print $5 }')"
  if [ "$used" -ge "$max" ]; then
    problems+=("disco de $path al ${used}% (máximo ${max}%)")
  fi
done

for service in postgres api worker; do
  # `ps` sin -a solo lista contenedores en marcha o reiniciándose.
  state="$("${COMPOSE[@]}" ps --format '{{.State}} {{.Health}}' "$service" 2>/dev/null || true)"
  case "$state" in
    'running healthy' | 'running ' | running) ;;
    *) problems+=("$service: ${state:-parado}") ;;
  esac
done

if [ "${#problems[@]}" -gt 0 ]; then
  printf '!! %s\n' "${problems[@]}" >&2
  exit 1
fi

url="$(env_var HOST_PING_URL)"
[ -z "$url" ] || curl -fsS -m 10 --retry 3 "$url" >/dev/null || echo "!! No se ha podido enviar el latido" >&2
echo ">> OK: disco y servicios"
