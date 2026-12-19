# Despliegue y rollback

- **Repo**: valeQR-infra · **Requisitos**: RNF-DISP-02

> Dominios reales (`valeqr.es`): `compose/edge/.env` con `APP_DOMAIN=app.valeqr.es`, `API_DOMAIN=api.valeqr.es` y los de staging; tras cambiarlo, **recrear** Caddy (`docker compose --project-directory compose/edge -f compose/edge/docker-compose.yml up -d --force-recreate caddy`): un `reload` no relee el entorno.

## API (`scripts/deploy.sh <tag> [prod|staging]`)
Se ejecuta en el VPS, en la raíz del repo, con el `.env` del entorno presente (por defecto producción: `compose/.env`) y `compose/edge/.env` (dominios). Staging: [staging.md](staging.md).

1. Guarda el tag actual en `.deploy/previous_tag` (staging: `.deploy/staging/`) y escribe el nuevo `API_TAG`.
2. Crea las redes del proxy si faltan y hace `pull` de `api`, `worker` y `migrate`.
3. Construye la imagen de `postgres` (con pgBackRest; en caché si no ha cambiado), arranca los relés si `PG_ARCHIVE_MODE=on` y `postgres`, y ejecuta **migraciones** (`migrate`, una sola vez).
4. `up -d api worker` (el worker siempre después de las migraciones).
5. `scripts/edge.sh`: actualiza y arranca Caddy o le hace recargar el Caddyfile.
6. Espera `healthy` de la API y el worker en `running` (hasta 60 s). Si falla: muestra logs y avisa para hacer rollback.
7. Comprueba `https://<dominio web>/v1/app-config` pasando por Caddy. Solo **avisa** si falla (DNS, certificado o proxy): un rollback no lo arreglaría.

La imagen de `postgres` se construye en el VPS (necesita salida a Docker Hub y a los repositorios de Alpine). Un despliegue que cambie su imagen o configuración **recrea PostgreSQL** (unos segundos de corte), también con el archivado apagado. Para actualizar pgBackRest hay que reconstruir sin caché (`docker compose … build --pull --no-cache postgres`).

**Rollback**: `scripts/rollback.sh [prod|staging]` (vuelve al tag de `.deploy/previous_tag`). Las migraciones no se revierten: deben ser expand/contract.

Tags: `sha-<commit>` o `vX.Y.Z` de `ghcr.io/gonzalodiazcanavate/valeqr-api`. **No usar `latest` en producción.** Sin token de GHCR: construir en local y cargar con `docker save | ssh … docker load` y `DEPLOY_SKIP_PULL=1` ([vps-bootstrap.md](vps-bootstrap.md) §8). Ningún workflow construye ni publica la imagen hoy (ese paso existía solo en el antiguo `ci.yml` de `valeQR-api`, ya eliminado): hay que construirla y subirla a mano desde `valeQR-api` (`docker build`, `docker tag`, `docker push`; ver `valeQR-api/docs/dev-and-ci.md`) **antes** de lanzar el despliegue, que solo hace `pull`.

## Web
**Todo el despliegue de la web se lanza a mano.** El automático (fusionar en `snapshot` → staging, tag → producción) necesita una CI en `valeQR-app`, que hoy no existe (ver «Para que sea automático»). Nada de lo de abajo se ha probado contra un VPS ni en GitHub Actions; `web-release.sh` está ensayado en local.

| Entorno | Ref de `valeQR-app` admitida |
|---|---|
| `staging` | rama `v‹ver›/snapshot` |
| `prod` | tag `v‹ver›` (lo crea el responsable al cerrar versión; hoy no hay ninguno) |

### Desde la máquina del operador (`scripts/web-release.sh`)
```bash
scripts/web-release.sh build staging v0.1.0/snapshot dist.tar.gz   # APP_DIR: checkout de la app (por defecto ../valeQR-app)
scripts/web-release.sh send  staging dist.tar.gz <usuario>@<vps>   # REMOTE_DIR: infra en el VPS (/opt/valeQR-infra)
```
- `build` construye lo que hay en `origin` (no el checkout local ni sus ficheros `.env`), en un directorio temporal, con `pnpm install --frozen-lockfile` y **sin** `VITE_API_URL` (la web usa `/v1` en su propio dominio).
- `send` sube el paquete por una sola conexión SSH, hace `git pull --ff-only` en el VPS y ejecuta `web-deploy.sh`.

### Workflow `deploy-web.yml`
`workflow_dispatch` con `target` (`staging` o `prod`) y `ref`. El job `build` llama a `web-release.sh build` y guarda `dist.tar.gz` como artefacto (14 días); el job `deploy`, sobre el *environment* `staging` o `production`, lo envía con `web-release.sh send`. El build ejecuta código de dependencias, por eso va en un job sin la clave SSH del VPS.

**Configurar en GitHub** (además de los `DEPLOY_*` de cada environment; la variable opcional `VITE_SENTRY_DSN` se describe en [monitoring.md](monitoring.md#sentry)):
- Secreto de repositorio `APP_DEPLOY_KEY` en `valeQR-infra`: clave privada de una *deploy key* **de solo lectura** de `valeQR-app`.
- Reviewers obligatorios en `production` (la aprobación previa). Comprobar que el plan de GitHub los permite en repositorios privados; si no, producción queda sin aprobación y conviene desplegarla solo con el script.

Como el resto de workflows, GitHub solo lo ofrece si el fichero está en la rama por defecto (`main`): hasta cerrar la versión, usar el script.

### En el VPS (`scripts/web-deploy.sh <dist.tar.gz> [prod|staging]`)
Descomprime en `<carpeta web>/releases/<timestamp>` (`/srv/autoqr/web` o `/srv/autoqr-staging/web`; `WEB_ROOT` lo cambia), comprueba `index.html`, cambia el symlink relativo `current` de forma atómica y conserva las últimas 5 versiones desplegadas. Volver a la anterior: repetir el despliegue de la ref anterior (en staging, donde solo hay rama, reapuntar el enlace en el VPS: `ln -sfn releases/<anterior> current`, dentro de la carpeta web).

### Para que sea automático (pendiente)
Al reintroducir la CI de `valeQR-app`: que, con las comprobaciones en verde, al fusionar en `v‹ver›/snapshot` o al etiquetar `v‹ver›` lance este workflow (`gh workflow run deploy-web.yml` con un token limitado a `actions:write` en `valeQR-infra`), con `target` y `ref`. El workflow tendrá que estar en `main`. La aprobación de producción sigue en el environment. Sustituir el job `build` por el artefacto de la CI de la app (descargarlo entre repositorios exige otro token) solo merece la pena si construir dos veces molesta.

## Workflow de GitHub (`.github/workflows/deploy.yml`)
`workflow_dispatch` con el tag como entrada, sobre el *environment* `production`. **Configurar en GitHub**: reviewers obligatorios en ese environment y los secretos `DEPLOY_HOST`, `DEPLOY_USER`, `DEPLOY_SSH_KEY`, `DEPLOY_KNOWN_HOSTS`. Ejecuta por SSH `git pull` + `scripts/deploy.sh <tag>`.

## Ramas y entornos
- **Producción** se despliega desde **tags** (`sha-<commit>` o `vX.Y.Z`) de imágenes construidas a mano a partir de `v‹ver›/release`, lanzando manualmente el workflow de despliegue. Nunca desde ramas de tarea ni `snapshot`.
- **Staging** se despliega con imágenes `sha-<commit>` construidas desde `v‹ver›/snapshot` ([staging.md](staging.md)). Fusionar en `snapshot` no dispara nada (no hay CI).
- Este repo no tiene CI: sus workflows son `deploy.yml`, `deploy-staging.yml` y `deploy-web.yml` (despliegues manuales). Las validaciones se ejecutan en local (ver `stack.md`).

## Pendiente
Despliegue automático de la web (hoy manual, ver arriba), smoke test externo tras el deploy, blue/green si el reinicio visible molesta.
