#!/usr/bin/env bash
# Construye el build de la web desde una ref publicada de valeQR-app y lo despliega en el VPS.
# Lo usan el operador y el workflow manual deploy-web.yml (ver docs/deploy.md).
#
#   scripts/web-release.sh build <prod|staging> <ref> <salida.tar.gz>
#       staging: rama v<ver>/snapshot · prod: tag v<ver>. APP_DIR: checkout de valeQR-app (../valeQR-app).
#       VITE_SENTRY_DSN (opcional): DSN de Sentry de la web; vacío = desactivado.
#   scripts/web-release.sh send <prod|staging> <dist.tar.gz> <usuario@host>
#       Sube el paquete y ejecuta web-deploy.sh allí. REMOTE_DIR: repo de infra en el VPS (/opt/valeQR-infra).
set -euo pipefail

USAGE='Uso: web-release.sh build <prod|staging> <ref> <salida.tar.gz> | send <prod|staging> <dist.tar.gz> <usuario@host>'
die() { echo "$*" >&2; exit 1; }

[ $# -eq 4 ] || die "$USAGE"
action="$1" target="$2"
case "$target" in prod | staging) ;; *) die "Entorno no válido: $target (prod o staging)" ;; esac

build() {
  local ref="$1" out="$2" app_dir remote_ref commit
  app_dir="${APP_DIR:-$(cd "$(dirname "$0")/../.." && pwd)/valeQR-app}"
  if [ "$target" = prod ]; then
    [[ "$ref" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Producción solo admite un tag v<ver>: $ref"
    remote_ref="refs/tags/$ref"
  else
    [[ "$ref" =~ ^v[0-9]+\.[0-9]+\.[0-9]+/snapshot$ ]] || die "Staging solo admite v<ver>/snapshot: $ref"
    remote_ref="refs/heads/$ref"
  fi

  # Se construye lo que hay en origin, sin tocar el checkout ni arrastrar ficheros locales (.env, cambios sin commit).
  git -C "$app_dir" fetch -q origin "$remote_ref"
  commit="$(git -C "$app_dir" rev-parse 'FETCH_HEAD^{commit}')"

  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  git -C "$app_dir" archive "$commit" | tar -x -C "$tmp"
  # Sin VITE_API_URL: la web llama a /v1 en su propio dominio (también si el shell la tiene definida).
  # Sentry: la app aún no lo integra (docs/monitoring.md). Mismos nombres de entorno que en Compose.
  local sentry_env="$target"
  [ "$target" != prod ] || sentry_env=production
  (cd "$tmp" && pnpm install --frozen-lockfile &&
    VITE_API_URL='' VITE_SENTRY_DSN="${VITE_SENTRY_DSN:-}" VITE_SENTRY_ENVIRONMENT="$sentry_env" pnpm build)
  [ -f "$tmp/dist/index.html" ] || die "El build no ha generado dist/index.html"
  tar -czf "$out" -C "$tmp/dist" .
  echo ">> $out ($target, $ref, commit $commit)"
}

send() {
  local archive="$1" host="$2" remote_dir
  [ -f "$archive" ] || die "No existe $archive"
  [[ "$host" != -* ]] || die "Destino no válido: $host"
  remote_dir="$(printf '%q' "${REMOTE_DIR:-/opt/valeQR-infra}")"
  # Una sola conexión: el paquete viaja por stdin a un temporal propio que se borra al terminar.
  # shellcheck disable=SC2029
  ssh "$host" "set -e; f=\$(mktemp); trap 'rm -f \"\$f\"' EXIT; cat >\"\$f\"; cd $remote_dir; git pull --ff-only; scripts/web-deploy.sh \"\$f\" $target" <"$archive"
}

case "$action" in
  build) build "$3" "$4" ;;
  send) send "$3" "$4" ;;
  *) die "$USAGE" ;;
esac
