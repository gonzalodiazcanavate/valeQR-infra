#!/usr/bin/env bash
# Construye el sitio público (valeQR-public, valeqr.es) desde un tag publicado y lo despliega en el VPS.
# Lo usa el operador (ver docs/deploy.md#sitio-público). Solo producción: no hay staging del sitio.
#
#   scripts/site-release.sh build <tag v<ver>> <salida.tar.gz>
#       SITE_DIR: checkout de valeQR-public (../valeQR-public). Construye lo que hay en origin, no el checkout local.
#   scripts/site-release.sh send <dist.tar.gz> <usuario@host>
#       Sube el paquete y ejecuta site-deploy.sh allí. REMOTE_DIR: repo de infra en el VPS (/opt/valeQR-infra).
set -euo pipefail

USAGE='Uso: site-release.sh build <v<ver>> <salida.tar.gz> | send <dist.tar.gz> <usuario@host>'
die() { echo "$*" >&2; exit 1; }

[ $# -eq 3 ] || die "$USAGE"
action="$1"

build() {
  local ref="$1" out="$2" site_dir commit
  site_dir="${SITE_DIR:-$(cd "$(dirname "$0")/../.." && pwd)/valeQR-public}"
  [[ "$ref" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Producción solo admite un tag v<ver>: $ref"
  [[ "$out" != -* ]] || die "Salida no válida: $out"

  # Se construye lo que hay en origin, sin tocar el checkout ni arrastrar ficheros locales (cambios sin commit, dist/).
  git -C "$site_dir" fetch -q origin "refs/tags/$ref"
  commit="$(git -C "$site_dir" rev-parse 'FETCH_HEAD^{commit}')"

  tmp="$(mktemp -d)" # global: el trap de salida lo usa tras volver de la función
  trap 'rm -rf "$tmp"' EXIT
  git -C "$site_dir" archive "$commit" | tar -x -C "$tmp"
  (cd "$tmp" && npm ci && npm run build)
  [ -f "$tmp/dist/index.html" ] || die "El build no ha generado dist/index.html"
  [ -f "$tmp/dist/404.html" ] || die "El build no ha generado dist/404.html (Caddy lo sirve con el 404)"
  # Las comprobaciones propias del repo (títulos, enlaces, CSP compatible, marca...) antes de empaquetar.
  (cd "$tmp" && node scripts/check-dist.mjs)
  tar -czf "$out" -C "$tmp/dist" .
  echo ">> $out (sitio, $ref, commit $commit)"
}

send() {
  local archive="$1" host="$2" remote_dir
  [ -f "$archive" ] || die "No existe $archive"
  [[ "$host" != -* ]] || die "Destino no válido: $host"
  remote_dir="$(printf '%q' "${REMOTE_DIR:-/opt/valeQR-infra}")"
  # Una sola conexión: el paquete viaja por stdin a un temporal propio que se borra al terminar.
  # shellcheck disable=SC2029
  ssh "$host" "set -e; f=\$(mktemp); trap 'rm -f \"\$f\"' EXIT; cat >\"\$f\"; cd $remote_dir; git pull --ff-only; scripts/site-deploy.sh \"\$f\"" <"$archive"
}

case "$action" in
  build) build "$2" "$3" ;;
  send) send "$2" "$3" ;;
  *) die "$USAGE" ;;
esac
