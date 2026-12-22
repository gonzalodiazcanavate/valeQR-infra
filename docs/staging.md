# Staging

- **Repo**: valeQR-infra · **Estado**: preparado y ensayado en local; **desplegado en el VPS y público en `https://staging.valeqr.es`** (2026-12-18, ver [vps-bootstrap.md](vps-bootstrap.md) §8 y §9; certificado de Let's Encrypt, correo por Brevo con `no-reply@valeqr.es`, login real verificado) · **Requisitos**: RNF-DISP-02

Entorno para probar lo fusionado en `v‹ver›/snapshot` antes de producción (`‹ver›` es la de cada repo: `‹ver-api›`, `‹ver-app›` y `‹ver-infra›` no tienen por qué coincidir). Comparte VPS con ella, pero no datos ni claves.

## Cómo está montado
| Proyecto Compose | Ficheros | Variables | Contiene |
|---|---|---|---|
| `autoqr` (producción) | `compose/docker-compose.yml` | `compose/.env` | `postgres`, `migrate`, `api`, `worker` |
| `autoqr-staging` | el anterior + `compose/staging/override.yml` | `compose/staging/.env` | los mismos, con BD propia y menos memoria |
| `autoqr-edge` | `compose/edge/docker-compose.yml` | `compose/edge/.env` | `caddy` (único con puertos 80/443) |

- Caddy llega a cada API por una red propia (`autoqr-proxy-prod`, `autoqr-proxy-staging`; alias `api-prod` y `api-staging`). Las API de un entorno no ven las del otro ni su PostgreSQL. Las redes las crean los scripts.
- Staging **no necesita que producción esté desplegada**: basta con dejar fuera de `compose/edge/.env` las líneas `APP_DOMAIN` y `API_DOMAIN` (ese sitio queda inactivo).
- Límites de memoria: postgres 384 MB, api 256 MB, worker 256 MB. En reposo, en local, cada API usa unos 55 MB.
- Las respuestas de staging llevan `X-Robots-Tag: noindex`.
- `VAPID_PRIVATE_KEY` vacía: el push queda inactivo (el worker lo registra y no envía). Para probarlo, generar un par **propio de staging** ([secrets.md](secrets.md#claves-vapid-web-push)).
- `SMTP_URL` vacío: no envía correos. Para probar invitaciones o recuperación de contraseña hace falta un buzón de pruebas del proveedor (N3); nunca direcciones reales de clientes.
- Los datos de staging son desechables: `backup.sh` solo copia producción y no archiva WAL (lo fuerza el override). No cargar datos personales reales.

## Primera puesta en marcha (operador, en este orden)
Requisitos: VPS preparado ([vps-bootstrap.md](vps-bootstrap.md)) y dominio registrado.

1. **DNS** (hecho en Cloudflare, «DNS only»): registros A de `staging.valeqr.es` y `api.staging.valeqr.es` al VPS (sobre AAAA, ver vps-bootstrap §6).
2. **Imagen de la API desde snapshot** (en la máquina del operador; no hay CI):
   ```bash
   cd valeQR-api && git checkout v‹ver-api›/snapshot && git pull --ff-only
   TAG=sha-$(git rev-parse --short HEAD)
   docker build -t ghcr.io/gonzalodiazcanavate/valeqr-api:$TAG .
   docker push ghcr.io/gonzalodiazcanavate/valeqr-api:$TAG   # token con write:packages
   ```
3. **En el VPS**, en `/opt/valeQR-infra` (debe estar en la `v‹ver-infra›/release` en curso, no en `main`: `git branch --show-current`; ver vps-bootstrap §3):
   ```bash
   mkdir -p /srv/autoqr-staging/web/releases /srv/autoqr/web/releases
   cp compose/staging/env.example compose/staging/.env   # rellenar: claves y contraseñas propias de staging
   cp compose/edge/env.example compose/edge/.env         # sin producción aún: borrar APP_DOMAIN y API_DOMAIN
   chmod 600 compose/staging/.env
   scripts/deploy.sh <tag> staging
   ```
   Cifrar después el `.env` en `secrets/staging.env.enc` ([secrets.md](secrets.md)).
4. **Web** (en la máquina del operador, desde `valeQR-infra`; detalle en [deploy.md](deploy.md#web)):
   ```bash
   scripts/web-release.sh build staging v‹ver-app›/snapshot dist.tar.gz
   scripts/web-release.sh send staging dist.tar.gz <usuario>@<vps>
   ```
5. **Primer administrador de plataforma** (en el VPS; la contraseña, por entorno y sin dejarla en el historial):
   ```bash
   read -rs BOOTSTRAP_PASSWORD && export BOOTSTRAP_PASSWORD BOOTSTRAP_EMAIL=tu@correo BOOTSTRAP_NAME='Tu nombre'
   docker compose --project-directory compose --env-file compose/staging/.env -p autoqr-staging \
     -f compose/docker-compose.yml -f compose/staging/override.yml --profile tools \
     run --rm -e BOOTSTRAP_EMAIL -e BOOTSTRAP_NAME -e BOOTSTRAP_PASSWORD migrate node dist/db/create-admin-cli.js
   unset BOOTSTRAP_PASSWORD
   ```
   Al entrar hay que dar de alta el MFA para usar las pantallas de plataforma.
6. **Comprobar**: `https://api.staging.valeqr.es/readyz`, `https://staging.valeqr.es/v1/app-config` e iniciar sesión en la web.

## Día a día
- **Desplegar una versión nueva**: paso 2 y después el workflow *Deploy API (staging)* con el tag, o `git pull --ff-only && scripts/deploy.sh <tag> staging` en el VPS.
- **Web nueva**: paso 4, o el workflow *Deploy Web* ([deploy.md](deploy.md#web)). Fusionar en `snapshot` no la despliega.
- **Rollback** de la API: `scripts/rollback.sh staging`.
- **Logs**: `docker compose -p autoqr-staging logs -f api worker`.
- **Vaciarlo** (borra su BD): `docker compose -p autoqr-staging down -v`. Comprobar dos veces el `-p`: con `autoqr` se borraría producción.

## Workflow `deploy-staging.yml`
`workflow_dispatch` con un tag `sha-<commit>`, sobre el *environment* `staging`, con secretos propios `DEPLOY_HOST`, `DEPLOY_USER`, `DEPLOY_SSH_KEY`, `DEPLOY_KNOWN_HOSTS`. GitHub solo ofrece lanzar un `workflow_dispatch` si el fichero está en la rama por defecto (`main`): hasta cerrar la versión, desplegar a mano en el VPS. No construye la imagen ni se dispara solo al fusionar en `snapshot`: eso requiere reintroducir la CI en `valeQR-api`.

## Ensayo en local
Sobre una **copia** del repo dentro de tu `$HOME` (Docker Desktop no monta `/tmp`): `.env` con valores ficticios, dominios `*.localhost` (Caddy usa su CA interna, sin contactar con Let's Encrypt), imagen construida en local y etiquetada como la de GHCR, y `DEPLOY_SKIP_PULL=1 scripts/deploy.sh <tag> staging`. Al terminar, `down -v` de los tres proyectos y `docker network rm autoqr-proxy-prod autoqr-proxy-staging`. No hacerlo en una máquina con un despliegue real.
