# Stack de producción y desarrollo

- **Repo**: valeQR-infra · **Estado**: validado en local (sin VPS aún) · **Requisitos**: RNF-DISP-01, RNF-COST-01, RNF-SEC-03

## Piezas
| Archivo | Para qué |
|---|---|
| `compose/dev.yml` | PostgreSQL 17 local con los roles reales y Mailpit: `docker compose -f compose/dev.yml up -d --wait` |
| `compose/docker-compose.yml` | Producción: `postgres`, `migrate` (perfil `tools`), `api`, `worker`; `s3-relay` y `s3-egress` (perfil `pgbackrest`, solo con `PG_ARCHIVE_MODE=on`; descartado en D124, no se usa) |
| `compose/staging/` | `override.yml` sobre el anterior y plantilla de variables ([staging.md](staging.md)) |
| `compose/edge/` | `caddy`, proxy público común a producción y staging, y sus variables (dominios, carpetas web y del sitio público) |
| `compose/monitoring/` | Uptime Kuma y su proxy de latidos, para una máquina distinta del VPS ([monitoring.md](monitoring.md)) |
| `compose/postgres/` | Imagen de PostgreSQL con pgBackRest y socat, para el archivado WAL ([backups.md](backups.md#wal-continuo-y-pitr-pgbackrest)) |
| `compose/initdb/01-roles.sh` | Crea roles y base `autoqr` en la primera inicialización del volumen |
| `compose/prod.env.example` | Variables de producción (`compose/.env` real, no versionado) |
| `caddy/Caddyfile` | TLS automático, CSP/HSTS, SPA, sitio público estático, proxy de `/v1` y del dominio de la API, ambos entornos |

## Worker (pg-boss)
- Servicio `worker`: misma imagen que `api` (`API_TAG`), comando `node dist/worker.js`, sin puertos. Como `api`, recibe `SENTRY_DSN` y `SENTRY_ENVIRONMENT` ([monitoring.md](monitoring.md#sentry)). Usa `DATABASE_URL` (rol `autoqr_app_login`), las claves `MFA_ENCRYPTION_KEY` y `QR_SIGNING_KEYS` (como la API) y las variables de email `SMTP_URL`, `EMAIL_FROM`, `APP_PUBLIC_URL` y las de push `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` y `VAPID_SUBJECT` (Web Push; sin la privada queda inactivo). `api` recibe solo `VAPID_PUBLIC_KEY` ([secrets.md](secrets.md#claves-vapid-web-push)).
- `stop_grace_period: 40s`: el worker, al recibir SIGTERM, espera hasta 25 s a los jobs en curso (`valeQR-api/docs/worker.md`). No bajarlo de 30 s. Comprobado en Compose: SIGTERM -> log de cierre -> exit 0.
- `healthcheck: disable: true`: la imagen trae un HEALTHCHECK HTTP de la API que el worker nunca cumpliría. `deploy.sh` comprueba que el contenedor siga `running`.
- Mismo endurecimiento que la API (`read_only`, `tmpfs /tmp`, `cap_drop: ALL`, `no-new-privileges`), 384 MB. Redes `db` + `edge` (necesita salida para SMTP/push).
- Las migraciones se ejecutan siempre antes de arrancar `api` y `worker` (`deploy.sh`).
- Tareas periódicas: **sin cron en el host**. Las programa pg-boss (hoy, la caducidad de tickets cada 15 min; `valeQR-api/docs/worker.md`): la migración registra la programación y el worker la ejecuta.

## Variables obligatorias
`api` y `worker` no arrancan en producción sin `MFA_ENCRYPTION_KEY` y `QR_SIGNING_KEYS` (ver [secrets.md](secrets.md)); tampoco con `APP_PUBLIC_URL` o `EMAIL_FROM` (este, solo el worker) vacías. Compose las exige (`:?`): si falta una, falla antes de tocar ningún contenedor. `migrate` no usa las claves. Los valores con espacios o `<>` van entre comillas en `compose/.env`, porque `backup.sh` lo carga con `source`.

## Ajustes opcionales de la API
`api` recibe además, con los mismos valores por defecto que `valeQR-api/src/config.ts` (si no se definen en `.env` no llega nada vacío): `TERMS_VERSION` y `PRIVACY_VERSION` (`1`; subirlas obliga a todos a volver a aceptar), `TERMS_URL` y `PRIVACY_URL` (`${APP_PUBLIC_URL}/legal/terms` y `/legal/privacy`; `APP_PUBLIC_URL` sin barra final), `SESSION_TTL_DAYS` (30), `PLATFORM_MFA_MAX_AGE_MIN` (720), `RATE_LIMIT_MAX` (300), `AUTH_RATE_LIMIT_MAX` (10), `REDEMPTION_RATE_LIMIT_MAX` (60) y `REDEMPTION_USER_RATE_LIMIT_MAX` (60). Están en `compose/prod.env.example` y `compose/staging/env.example`. Publicar una versión nueva de los términos es cambiar `TERMS_VERSION` en el `.env` del entorno y volver a ejecutar `deploy.sh`. El `worker` no los usa y no los recibe. Al añadir una variable a `valeQR-api/src/config.ts` hay que reflejarla aquí.

## Mailpit (solo desarrollo)
`compose/dev.yml` incluye Mailpit (`axllent/mailpit`, tag fijo): SMTP en `127.0.0.1:1025` (`SMTP_URL=smtp://127.0.0.1:1025`) y bandeja web en `http://localhost:8025`. No entrega nada fuera de la máquina. En staging y producción `SMTP_URL` apunta al proveedor real (aún por decidir, pregunta N3); vacío = sin envío.

## Roles de base de datos
| Rol | Uso |
|---|---|
| `postgres` (superusuario) | Solo administración y `pg_dump` desde el contenedor |
| `autoqr_owner` | Dueño de la BD; ejecuta migraciones (`MIGRATION_DATABASE_URL`) |
| `autoqr_app` (NOLOGIN) | Permisos mínimos + RLS; lo crea `01-roles.sh` |
| `autoqr_app_login` | Login de la API, `NOINHERIT`: no ve tablas hasta `SET ROLE autoqr_app` (lo hace `withTenant`). Probado: `SELECT` directo → *permission denied*; tras `SET ROLE` → ok |

Las contraseñas solo se aplican al crear el volumen; cambiarlas después requiere `ALTER ROLE`.

## Redes y límites
- `db` (`internal: true`): PostgreSQL, API, worker y migraciones. Sin salida a internet.
- `relay` (interna) y `backup`: solo para los relés de copias. PostgreSQL llega al S3 por ellos sin salir de `db`.
- `edge`: API y worker (salida para email y push).
- `autoqr-proxy-prod` / `autoqr-proxy-staging` (externas, las crean los scripts): Caddy y la API de cada entorno.
- Solo Caddy publica puertos (80, 443 TCP/UDP). Límites de memoria: postgres 1 GB, api 512 MB, worker 384 MB, caddy 256 MB (VPS de 4 GB).
- API: `read_only`, `tmpfs /tmp`, `cap_drop: ALL`, `no-new-privileges`.

## Caddy
- Proyecto Compose propio (`compose/edge/`, `scripts/edge.sh`). Dominios por `APP_DOMAIN`, `API_DOMAIN`, `STAGING_APP_DOMAIN` y `STAGING_API_DOMAIN`; el que falte deja ese sitio inactivo. El sitio público (`SITE_DOMAIN`, ver abajo) sigue la misma regla.
- **La web llama a la API en su propio dominio**: `APP_DOMAIN/v1/*` va a la API (como el proxy de Vite en desarrollo) y el resto es la SPA. Así no hace falta CORS y la web puede leer la cookie CSRF. Por eso el build de la web va sin `VITE_API_URL`.
- `API_DOMAIN` sigue publicado para la monitorización (no hay app móvil: solo web, ADR-018). `CORS_ORIGINS` queda vacía (sin CORS) salvo que aparezca otro origen.
- **Formulario de contacto**: el sitio público pasa solo `/v1/contact` a la API de producción (mismo origen: sin CORS ni cambios en la CSP).
- IP del cliente: Caddy descarta el `X-Forwarded-For` que envíe el cliente y pone la real; la API confía en ella (`TRUST_PROXY`) para el límite por IP y la auditoría. No configurar `trusted_proxies` ni poner otro proxy delante sin revisar esto.
- **Eventos SSE** (`/v1/events`, T77): ruta propia (`(events)`) con `flush_interval -1`, tanto en `APP_DOMAIN/v1/events` como en `API_DOMAIN`; la API responde `Cache-Control: no-transform` y así `encode` no la comprime ni la retiene. Caddy no impone tiempo máximo a la respuesta (la API cierra cada stream a los 15 min). Probado con Caddy 2 delante de la API: las tramas llegan al instante y sin `Content-Encoding`.
- La SPA se sirve desde `<carpeta>/current` (enlace **relativo** a `releases/…`, ver `deploy.md`).
- CSP estricta (`default-src 'self'`, `connect-src 'self'` más, si se define `SENTRY_CONNECT_SRC`, el host de ingesta de Sentry), HSTS, `Permissions-Policy` con cámara solo propia. `index.html` (también en rutas internas) se revalida siempre; `/assets/*` inmutables.
- `/.well-known/apple-app-site-association` con `Content-Type: application/json`: resto de la preparación de app links; **no se completa** (T92 aplazada: solo web, ADR-018) y puede retirarse del Caddyfile.
- **`X-Robots-Tag: noindex, nofollow` en la SPA** (N9): `APP_DOMAIN` y staging lo envían en la rama `handle` de la SPA (`(web)`), no en `/v1/*`: la API no cambia y el resto de cabeceras de la SPA tampoco (comprobado comparando las respuestas con el Caddyfile anterior). `robots.txt` no basta para sacar la SPA de los buscadores.
- Se monta la carpeta `caddy/` entera: `scripts/edge.sh` recarga sin cortes tras un `git pull`.

### Sitio público (`SITE_DOMAIN`, T135)
Sitio estático de `valeQR-public` (`valeqr.es`). Fragmentos `(site)` y `(site_headers)` del Caddyfile.
- **Inactivo por defecto**: sin `SITE_DOMAIN` el sitio escucha en `http://site.disabled.invalid` (solo HTTP, sin certificado ni DNS), como los demás. `SITE_WWW_DOMAIN` lo deriva `compose/edge/docker-compose.yml` (`www.` + `SITE_DOMAIN`, o `http://www.site.disabled.invalid`); `www` → **301** al apex conservando ruta y *query*. Con `SITE_DOMAIN` definido, Caddy pide certificado para el apex y para `www`: ambos registros DNS deben existir antes.
- **Carpeta**: volumen `SITE_ROOT` (por defecto `/srv/autoqr/site`) montado en `/srv/site`; se sirve `/srv/site/current` (symlink relativo a `releases/…`, [deploy.md](deploy.md#sitio-público)).
- **Sin SPA**: `file_server` sin `try_files … /index.html`. Un directorio sin barra final (`/funcionalidades`) se redirige a la forma con barra (**308**, lo hace `file_server`); una ruta inexistente responde **404 real** con el cuerpo de `/404.html` (`handle_errors` solo para 404; otros errores, la respuesta por defecto). `/404.html` también es accesible directamente (200, la página lleva `noindex`).
- **Cabeceras** (también en la 404): HSTS (`max-age=31536000; includeSubDomains`, igual que la SPA), `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`, `Permissions-Policy: camera=(), geolocation=(), microphone=()`, CSP `default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; font-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'` y sin `Server`. `encode zstd gzip`.
- **Caché**: `Cache-Control: public, max-age=31536000, immutable` para `/_astro/*` (CSS, imágenes y fuentes con hash) y `/fonts/*`; `no-cache` para el resto (HTML, `og/`, `robots.txt`, sitemaps, favicon) y para la 404.
- `includeSubDomains` en el apex cubre todos los subdominios de `valeqr.es`: cualquier subdominio futuro debe servirse por HTTPS.

## Validación
Sin CI: se ejecutan en local `node scripts/docs-check.mjs`, `docker compose ... config -q` de producción, staging, edge y monitoring (con `.env` de prueba rellenos, fuera del repo), `docker compose -f compose/dev.yml config -q`, `caddy validate` y `shellcheck -x scripts/*.sh` (estos dos, con contenedores si no están instalados; `caddy validate` necesita los dominios; los del sitio público tienen valor por defecto inactivo y se prueban también con `-e SITE_DOMAIN=valeqr.es -e SITE_WWW_DOMAIN=www.valeqr.es`: `docker run --rm --env-file compose/edge/env.example -v "$PWD/caddy:/etc/caddy:ro" caddy:2 caddy validate --config /etc/caddy/Caddyfile`) y `actionlint` si se toca un workflow.

## Decisiones y deuda
- Staging comparte VPS y Caddy con producción: una caída del VPS o de Caddy afecta a ambos ([staging.md](staging.md)).
- Proveedor de email real sin decidir (N3): hoy solo Mailpit en dev.
