# Stack de producción y desarrollo

- **Repo**: valeQR-infra · **Estado**: validado en local (sin VPS aún) · **Requisitos**: RNF-DISP-01, RNF-COST-01, RNF-SEC-03

## Piezas
| Archivo | Para qué |
|---|---|
| `compose/dev.yml` | PostgreSQL 17 local con los roles reales y Mailpit: `docker compose -f compose/dev.yml up -d --wait` |
| `compose/docker-compose.yml` | Producción: `postgres`, `migrate` (perfil `tools`), `api`, `worker`, `caddy` |
| `compose/initdb/01-roles.sh` | Crea roles y base `autoqr` en la primera inicialización del volumen |
| `compose/prod.env.example` | Variables necesarias (`compose/.env` real, no versionado) |
| `caddy/Caddyfile` | TLS automático, CSP/HSTS, SPA, proxy a la API |

## Worker (pg-boss)
- Servicio `worker`: misma imagen que `api` (`API_TAG`), comando `node dist/worker.js`, sin puertos. Usa `DATABASE_URL` (rol `autoqr_app_login`), las claves `MFA_ENCRYPTION_KEY` y `QR_SIGNING_KEYS` (como la API) y las variables de email `SMTP_URL`, `EMAIL_FROM`, `APP_PUBLIC_URL`.
- `stop_grace_period: 40s`: el worker, al recibir SIGTERM, espera hasta 25 s a los jobs en curso (`valeQR-api/docs/worker.md`). No bajarlo de 30 s. Comprobado en Compose: SIGTERM -> log de cierre -> exit 0.
- `healthcheck: disable: true`: la imagen trae un HEALTHCHECK HTTP de la API que el worker nunca cumpliría. `deploy.sh` comprueba que el contenedor siga `running`.
- Mismo endurecimiento que la API (`read_only`, `tmpfs /tmp`, `cap_drop: ALL`, `no-new-privileges`), 384 MB. Redes `db` + `edge` (necesita salida para SMTP/push).
- Las migraciones se ejecutan siempre antes de arrancar `api` y `worker` (`deploy.sh`).
- Tareas periódicas: **sin cron en el host**. Las programa pg-boss (hoy, la caducidad de tickets cada 15 min; `valeQR-api/docs/worker.md`): la migración registra la programación y el worker la ejecuta.

## Variables obligatorias
`api` y `worker` no arrancan en producción sin `MFA_ENCRYPTION_KEY` y `QR_SIGNING_KEYS` (ver [secrets.md](secrets.md)); tampoco con `APP_PUBLIC_URL` o `EMAIL_FROM` (este, solo el worker) vacías. Compose las exige (`:?`): si falta una, falla antes de tocar ningún contenedor. `migrate` no usa las claves. Los valores con espacios o `<>` van entre comillas en `compose/.env`, porque `backup.sh` lo carga con `source`.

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
- `db` (`internal: true`): PostgreSQL, API y migraciones. Sin salida a internet.
- `edge`: Caddy y API (la API necesita salida para email y push).
- Solo Caddy publica puertos (80, 443 TCP/UDP). Límites de memoria: postgres 1 GB, api 512 MB, worker 384 MB, caddy 256 MB (VPS de 4 GB).
- API: `read_only`, `tmpfs /tmp`, `cap_drop: ALL`, `no-new-privileges`.

## Caddy
- Dominios por `APP_DOMAIN` y `API_DOMAIN`. La SPA se sirve desde `${WEB_ROOT}/current` (symlink atómico, ver `deploy.md`).
- CSP estricta (`default-src 'self'`, `connect-src` solo la API), HSTS, `Permissions-Policy` con cámara solo propia. `index.html` sin caché; `/assets/*` inmutables.
- `/.well-known/apple-app-site-association` con `Content-Type: application/json`. `assetlinks.json` y el AASA los aporta la SPA (`public/.well-known/`, pendiente en `valeQR-app`).
- CORS lo gestiona la API (`CORS_ORIGINS`, implementado en `valeQR-api`); Caddy no lo toca.

## Validación
Sin CI: se ejecutan en local `node scripts/docs-check.mjs`, `docker compose -f compose/docker-compose.yml config -q` (con un `compose/.env` de prueba con todas las variables rellenas) y `docker compose -f compose/dev.yml config -q`, `caddy validate` y `shellcheck scripts/*.sh` (estos dos, con contenedores si no están instalados).

## Decisiones y deuda
- Staging compartiendo VPS aún no está definido (conflicto de puertos 80/443); se resolverá al elegir proveedor.
- Proveedor de email real sin decidir (N3): hoy solo Mailpit en dev.
