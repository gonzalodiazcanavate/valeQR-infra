# Monitorización y gestión de errores

- **Repo**: valeQR-infra · **Requisitos**: RNF-DISP-01, RNF-DISP-02, RNF-DUR-01 · **Roles implicados**: operador
- **Estado**: preparada y ensayada en local, **parcial** (2026-12-18): `host-check.sh` ya corre por cron en el VPS (sin `HOST_PING_URL`: sin latido hasta tener monitor); faltan máquina de monitorización, dominio, proveedor de correo y cuenta de Sentry.

## Propósito
Enterarse por email, antes que los usuarios, de que algo ha caído, el disco se llena o las copias han dejado de hacerse.

| Qué | Cómo | Estado |
|---|---|---|
| Web y API caídas, certificado a punto de caducar | Uptime Kuma, desde otra máquina | Compose y runbook listos |
| Disco, contenedores y worker | `scripts/host-check.sh` (cron en el VPS) + latido | Listo |
| Archivado WAL | `scripts/pgbackrest.sh check` + `PGBACKREST_PING_URL` | Listo (con el archivado activo) |
| Copia diaria | `scripts/backup.sh` + `BACKUP_PING_URL` | Listo |
| Errores de la aplicación | Sentry SaaS, región UE | `api` y `worker` ya lo integran (T118, inactivo sin DSN); `app` solo las variables |

## Uptime Kuma (`compose/monitoring/`)
- **En otra máquina** (VPS mínimo de otro proveedor o centro de datos, o un equipo propio siempre encendido con IP pública). En el VPS de producción, una caída suya no avisaría.
- La interfaz escucha solo en `127.0.0.1:3001`: `ssh -L 3001:127.0.0.1:3001 <usuario>@<monitor>` y abrir `http://localhost:3001`.
- `push-proxy` (Caddy) publica en `KUMA_PUSH_DOMAIN` **solo `/api/push/*`**, para que el VPS envíe los latidos.
- La configuración (monitores, contraseña SMTP, historial) vive en el volumen `autoqr-monitoring_kuma_data`, no en el repo: este runbook es su fuente. Se puede guardar una copia del volumen parando antes `uptime-kuma`; contiene secretos.
- **Alternativa sin máquina propia**: un servicio externo con comprobaciones HTTP y latidos (UptimeRobot, Better Stack, healthchecks.io solo para latidos). Las variables `*_PING_URL` admiten cualquier URL que se llame con GET.

### Puesta en marcha (operador)
1. DNS: registro A de `push.autoqr.com` a la máquina de monitorización; firewall con 22, 80 y 443 ([vps-bootstrap.md](vps-bootstrap.md) §1–3).
2. En ella, con el repo clonado:
   ```bash
   cp compose/monitoring/env.example compose/monitoring/.env   # ajustar KUMA_PUSH_DOMAIN
   docker compose --project-directory compose/monitoring -f compose/monitoring/docker-compose.yml up -d
   ```
3. Entrar por el túnel SSH **en cuanto arranque** y crear el usuario administrador (contraseña larga; activar 2FA en *Settings → Security*). Elegir SQLite si lo pregunta.
4. *Settings → Notifications → Email (SMTP)*: servidor, puerto, usuario y clave del proveedor de correo (pregunta N3; puede ser una cuenta distinta de la de la aplicación), remitente y destinatario del operador. Marcar **Default enabled** y **Apply on all existing monitors**, y pulsar **Test**.
5. Crear los monitores de las tablas.
6. Probarlo: con un monitor de staging creado, `docker compose -p autoqr-staging stop api`, esperar el correo y volver a arrancar (`start api`). En producción (`-p autoqr`), solo en una ventana de mantenimiento.

### Monitores HTTP
Intervalo 60 s y 2 reintentos (avisa con la caída > 2 min). Activar *Certificate Expiry Notification*.

| Nombre | URL | Tipo y condición |
|---|---|---|
| API viva | `https://api.autoqr.com/healthz` | HTTP, 200 |
| API y BD | `https://api.autoqr.com/readyz` | HTTP, 200 (503 si no hay BD) |
| Web | `https://app.autoqr.com/` | Palabra clave `<div id="root">` |
| Web → API | `https://app.autoqr.com/v1/app-config` | Palabra clave `min_app_version` |
| Staging (opcional) | `https://api.staging.autoqr.com/readyz` y `https://staging.autoqr.com/` | Como las de producción |

`/healthz` y `/readyz` **solo en el dominio de la API**: en el de la web devuelven `index.html` con 200 y el monitor estaría siempre verde.

### Latidos (monitores «Push»)
Cada monitor da una URL `https://<KUMA_PUSH_DOMAIN>/api/push/<token>` (la interfaz la muestra con `localhost:3001`: cambiar el origen). Pegarla en `compose/.env` **sin la parte `?status=…`** (el fichero se carga con `source`). Quien conozca la URL puede fingir latidos: no publicarla.

| Nombre | Variable | La envía | Heartbeat Interval | Reintentos |
|---|---|---|---|---|
| Host | `HOST_PING_URL` | `host-check.sh`, cada 5 min | 420 s | 1 |
| WAL | `PGBACKREST_PING_URL` | `pgbackrest.sh check`, cada 15 min | 1200 s | 0 |
| Copia diaria | `BACKUP_PING_URL` | `backup.sh`, cada día | 90000 s (25 h) | 0 |

Crear el de WAL **al activar el archivado** ([backups.md](backups.md)); antes solo daría falsos avisos.

## Disco, contenedores y worker (`scripts/host-check.sh`)
Comprueba que `/` y la carpeta de datos de Docker estén por debajo de `DISK_MAX_PERCENT` (80) y que `postgres`, `api` y `worker` estén en marcha (y sanos, si tienen healthcheck). El worker no escucha en ningún puerto: es la única comprobación de que sigue vivo (no detecta un worker en marcha pero atascado). Si todo va bien llama a `HOST_PING_URL`; si algo falla escribe el motivo, sale con error y **no** llama.

Cron del VPS:
```
*/5 * * * * cd /opt/valeQR-infra && scripts/host-check.sh >>/var/log/autoqr-host-check.log 2>&1
```
Con staging desplegado, `scripts/host-check.sh staging` y su propio latido (`HOST_PING_URL` de `compose/staging/.env`); mientras staging se arranque bajo demanda, no vigilarlo.

Al recibir el aviso: mirar el final de ese log. Disco: `df -h`, `docker system df`, `docker image prune`, y el WAL sin archivar ([backups.md](backups.md#vigilar)).

## Sentry
`api` y `worker` integran el SDK desde T118 y `app` desde T119 (inactivo sin DSN, sin PII).

| Variable | Dónde | Notas |
|---|---|---|
| `SENTRY_DSN` | `compose/.env`, `compose/staging/.env` | La reciben `api` y `worker`. Vacía = desactivado |
| `SENTRY_ENVIRONMENT` | Compose | `production` o `staging`, ya fijado |
| `SENTRY_CONNECT_SRC` | `compose/edge/.env` | Host de ingesta que la CSP de la web admite en `connect-src`. Recomendado `https://*.ingest.de.sentry.io` (UE). Vacía = la CSP queda en `'self'` y la web no puede enviar. Tras cambiarla: `scripts/edge.sh` (recrea Caddy; un `reload` no relee el entorno) |
| `VITE_SENTRY_DSN` | Variable de Actions del repo `valeQR-infra`, o el shell de `web-release.sh build` | Se incrusta en el build (es pública). `VITE_SENTRY_ENVIRONMENT` la pone el script |

Operador: crear la cuenta en la **región UE** (el DSN termina en `.de.sentry.io`), un proyecto para `api`/`worker` y otro para `app`, firmar el DPA, activar el filtrado de datos en el servidor (*Security & Privacy*: *Data Scrubber*, no guardar IP) y alertas por email de errores nuevos y picos.

Requisitos para la integración en código (cumplidos en `api` y `worker`, ver `valeQR-api/docs/foundation.md`; opcionales `SENTRY_RELEASE` y `SENTRY_TRACES_SAMPLE_RATE`, sin trazas por defecto):
- Desactivado si no hay DSN. `sendDefaultPii: false`; sin cuerpos, cabeceras, cookies, parámetros de URL (llevan tokens de invitación y contraseña) ni emails; identificar por `user_id`/`org_id` como mucho. Sin grabación de sesiones (`valeQR-docs`: seguridad y política de privacidad).
- En `app`, la CSP del Caddyfile se abre **solo** al host de ingesta UE mediante `SENTRY_CONNECT_SRC` (D121; no hay túnel por `/v1`). Para activar la web: DSN en el build **y** `SENTRY_CONNECT_SRC` en `compose/edge/.env`; sin lo segundo el navegador bloquea el envío. Es una variable común a producción y staging (comparten Caddy).
- Los errores salen por la red `edge`, que `api` y `worker` ya tienen.

## Seguridad y privacidad
Uptime Kuma solo consulta rutas públicas, sin credenciales. Los latidos no llevan datos. Las alertas van al correo del operador.

## Límites
- Nadie vigila a la máquina de monitorización: revisarla de vez en cuando o añadirle una comprobación externa gratuita.
- Sin métricas (CPU, RAM, latencia, tasa 5xx, cola de jobs): fase posterior (`valeQR-docs/docs/11`).

## Ensayo local (2026-12-14)
Stack de producción (`deploy.sh`, con la imagen de API construida en local) y `compose/monitoring` en una copia del repo, con Mailpit como SMTP, Uptime Kuma 2.5 configurado por su API de socket (no por la interfaz) y sin salida a su servidor de versiones. Comprobado: monitores HTTP y de palabra clave contra `api-prod`, latido de `host-check.sh` por HTTPS a través de `push-proxy` (CA interna de Caddy), 404 en el resto de rutas públicas, fallo por disco y por `api`/`worker` parados, correos de caída (también por falta de latido) y de recuperación.

**Sin probar**: máquina de monitorización y certificado reales, los pasos en la interfaz de Kuma, un proveedor de correo, la web a través de Caddy (dominios reales), los latidos de copias y la medida de la carpeta de datos de Docker (con Docker Desktop está en su máquina virtual).

## Historial de cambios
| Fecha | Cambio | PR |
|---|---|---|
| 2026-12-14 | Uptime Kuma, `host-check.sh`, variables de Sentry (T74) | — |
| 2026-12-18 | `api` y `worker` integran Sentry (T118) | — |
