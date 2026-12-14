#!/usr/bin/env bash
# Despliega el build de la SPA de forma atómica. Uso: scripts/web-deploy.sh <ruta/al/dist.tar.gz> [prod|staging]
# El build va sin VITE_API_URL: la web llama a /v1 en su propio dominio.
# Deja releases/<timestamp> y apunta el symlink `current` (lo que sirve Caddy).
set -euo pipefail

ARCHIVE="${1:?Uso: web-deploy.sh <dist.tar.gz> [prod|staging]}"
case "${2:-prod}" in
  prod) default_root=/srv/autoqr/web ;;
  staging) default_root=/srv/autoqr-staging/web ;;
  *) echo "Entorno no válido: $2 (prod o staging)" >&2; exit 1 ;;
esac
WEB_ROOT="${WEB_ROOT:-$default_root}"
KEEP="${KEEP_RELEASES:-5}"

name="$(date -u +%Y%m%d%H%M%S)"
release="$WEB_ROOT/releases/$name"
mkdir -p "$release"
tar -xzf "$ARCHIVE" -C "$release"
[ -f "$release/index.html" ] || { echo "El paquete no contiene index.html" >&2; rm -rf "$release"; exit 1; }

# Enlace relativo: Caddy ve la carpeta montada en otra ruta (/srv/web) y uno absoluto quedaría roto.
ln -sfn "releases/$name" "$WEB_ROOT/current.tmp"
mv -Tf "$WEB_ROOT/current.tmp" "$WEB_ROOT/current"
echo ">> Web desplegada: $release"

# Conserva las últimas KEEP versiones según el nombre (fecha de despliegue): la fecha del directorio es la del
# build, y redesplegar un paquete antiguo borraría la versión recién activada.
# shellcheck disable=SC2012
ls -1d "$WEB_ROOT"/releases/* | sort -r | tail -n +"$((KEEP + 1))" | xargs -r rm -rf
