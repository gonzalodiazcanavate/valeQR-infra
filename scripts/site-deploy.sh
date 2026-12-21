#!/usr/bin/env bash
# Despliega el sitio público (valeqr.es) de forma atómica. Uso: scripts/site-deploy.sh <ruta/al/dist.tar.gz>
# Deja releases/<timestamp> y apunta el symlink `current` (lo que sirve Caddy en /srv/site/current).
# Análogo a web-deploy.sh; SITE_ROOT (por defecto /srv/autoqr/site) es el volumen que monta compose/edge.
set -euo pipefail

ARCHIVE="${1:?Uso: site-deploy.sh <dist.tar.gz>}"
[ -f "$ARCHIVE" ] || { echo "No existe $ARCHIVE" >&2; exit 1; }
SITE_ROOT="${SITE_ROOT:-/srv/autoqr/site}"
KEEP="${KEEP_RELEASES:-5}"

name="$(date -u +%Y%m%d%H%M%S)"
release="$SITE_ROOT/releases/$name"
mkdir -p "$release"
tar -xzf "$ARCHIVE" -C "$release"
# Sin estos dos ficheros Caddy serviría 404 en la portada o un cuerpo vacío en los errores: no se activa.
for f in index.html 404.html; do
  [ -f "$release/$f" ] || { echo "El paquete no contiene $f" >&2; rm -rf "$release"; exit 1; }
done

# Enlace relativo: Caddy ve la carpeta montada en otra ruta (/srv/site) y uno absoluto quedaría roto.
ln -sfn "releases/$name" "$SITE_ROOT/current.tmp"
mv -Tf "$SITE_ROOT/current.tmp" "$SITE_ROOT/current"
echo ">> Sitio desplegado: $release"

# Conserva las últimas KEEP versiones según el nombre (fecha de despliegue), como web-deploy.sh.
# shellcheck disable=SC2012
ls -1d "$SITE_ROOT"/releases/* | sort -r | tail -n +"$((KEEP + 1))" | xargs -r rm -rf
