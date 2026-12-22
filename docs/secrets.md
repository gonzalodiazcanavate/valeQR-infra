# Secretos

- **Repo**: valeQR-infra · **Requisitos**: RNF-SEC-03

## Principios
Nada secreto en claro en git, CI ni logs. Cifrado con **sops + age**; cada secreto se descifra solo donde se usa.

## Dónde vive cada cosa
| Secreto | Dónde |
|---|---|
| `compose/.env` de producción | Cifrado en `secrets/prod.env.enc` (sops); se descifra en el VPS al desplegar |
| `CONTACT_EMAIL_TO` (buzón personal del operador que recibe el formulario de contacto) | En `compose/.env` / `secrets/*.env.enc`; la recibe `api`. No se escribe en el repo |
| `SMTP_URL` (usuario y clave SMTP de Brevo, con codificación URL) | En `compose/.env` / `secrets/*.env.enc`; la reciben `api` y `worker`. Credenciales del operador en `~/.valeqr-secrets/brevo-smtp-*.txt` |
| (descartado, D124) `PGBACKREST_S3_KEY`, `PGBACKREST_S3_KEY_SECRET`, `PGBACKREST_CIPHER_PASS` (WAL y PITR) | En `compose/.env` / `secrets/prod.env.enc`; las recibe `postgres`. La contraseña de cifrado **además fuera del VPS** (sin ella no hay restauración; no se cambia sin crear un repositorio nuevo) |
| Clave privada age del VPS (descifrar `.enc`) | Solo en el VPS (`~/.config/sops/age/keys.txt`) + copia del operador |
| Clave privada age de **backups** | **Nunca** en el VPS; custodia del operador |
| `QR_SIGNING_KEYS` (firma de los QR, con `kid`) | En `compose/.env` / `secrets/prod.env.enc`; la reciben `api` y `worker`. Rotables con solape (ver abajo) |
| `VAPID_PRIVATE_KEY` (Web Push; con `VAPID_PUBLIC_KEY` y `VAPID_SUBJECT`, que no son secretos) | En `compose/.env` / `secrets/*.env.enc`; la privada solo la recibe `worker`, la pública `api` y `worker`. Vacía = push inactivo. Un par distinto por entorno. [Generación y rotación](#claves-vapid-web-push) |
| `MFA_ENCRYPTION_KEY` (cifra el secreto TOTP) | En `compose/.env` / `secrets/prod.env.enc`; la reciben `api` y `worker`. Admite una sola clave: cambiarla invalida los MFA dados de alta |
| ~~`CONTRACT_DEPLOY_KEY`~~ | **Ya no hace falta**: `valeQR-contract` está retirado y `api`/`app` llevan sus esquemas en `src/contract/` (ADR-017 de `valeQR-docs`). Si existe, borrar el secreto en `valeQR-api` y `valeQR-app` y la deploy key en `valeQR-contract` |
| `compose/staging/.env` | Cifrado en `secrets/staging.env.enc`; claves y contraseñas **distintas** de las de producción |
| `compose/edge/.env`, `compose/monitoring/.env` | No son secretos (dominios, carpetas y puertos); no se versionan |
| `HOST_PING_URL`, `PGBACKREST_PING_URL`, `BACKUP_PING_URL` (latidos) | En el `.env` del entorno (cifrado con él). Sensibles: quien las conozca puede fingir latidos |
| `SENTRY_DSN` | En el `.env` del entorno. El de la web (`VITE_SENTRY_DSN`) es público: *variable* de Actions, no secreto |
| Administrador de Uptime Kuma y contraseña SMTP de las alertas | En el volumen de Kuma, en la máquina de monitorización, fuera de sops; guardar el acceso en el gestor de contraseñas ([monitoring.md](monitoring.md)) |
| `DEPLOY_*` | Secretos de los environments `production` y `staging` de este repo |
| `APP_DEPLOY_KEY` | Secreto del repositorio `valeQR-infra`: deploy key de solo lectura de `valeQR-app`, para `deploy-web.yml` |

La plantilla de `secrets/prod.env.enc` es `compose/prod.env.example`: se rellena como `compose/.env` y se cifra entero. La de `secrets/staging.env.enc` es `compose/staging/env.example`. Producción y staging usan claves distintas; en los comandos de abajo, para staging cambiar las rutas (`compose/staging/.env`, `secrets/staging.env.enc`) y, al levantar contenedores, usar los ficheros y el `-p autoqr-staging` de [staging.md](staging.md) (el tag está en `.deploy/staging/deployed_tag`).

## Uso
```bash
cp .sops.yaml.example .sops.yaml                # sustituir por la clave pública age real
mkdir -p secrets
sops --encrypt --filename-override secrets/prod.env.enc --input-type dotenv --output-type dotenv compose/.env > secrets/prod.env.enc
sops --input-type dotenv --output-type dotenv secrets/prod.env.enc          # editar en el sitio
(umask 077; sops --decrypt --input-type dotenv --output-type dotenv secrets/prod.env.enc > compose/.env)
```
Las opciones `--input-type`/`--output-type` son necesarias porque la extensión `.enc` no indica el formato, y `--filename-override` porque la regla de `.sops.yaml` se aplica a la ruta del fichero cifrado.

`docker compose config` **sin `-q`** imprime los secretos en claro: no usarlo en logs ni CI.
`.gitignore` excluye `compose/.env`, `compose/staging/.env`, `compose/edge/.env`, `compose/monitoring/.env` y `*.key`.

## Rotación
Contraseñas de BD: `ALTER ROLE` + actualizar `.env` + redeploy. Claves age: generar nueva, re-cifrar (`sops updatekeys`), retirar la antigua. Deploy keys: crear nueva, actualizar el secreto, borrar la antigua.

## Rotación de las claves de firma de QR

`QR_SIGNING_KEYS=kid:base64,kid:base64,...`: la **primera firma**, **todas verifican**. El `kid` viaja dentro de cada QR. Detalle del formato en `valeQR-api/docs/qr.md`.

Cuándo: de forma periódica (se sugiere una vez al año) y siempre que se sospeche una filtración.

### 1. Añadir la clave nueva (sin invalidar nada)
1. En la máquina del operador, generar la clave con `openssl rand -base64 32` (base64 estándar; base64url se rechaza) y elegir un `kid` nuevo, p. ej. `202701`. **No reutilizar nunca un `kid` retirado.**
2. Editar `secrets/prod.env.enc` (comando «editar en el sitio») y ponerla **al principio**: `QR_SIGNING_KEYS=202701:‹nueva›,‹kid anterior›:‹anterior›`.
3. Versionar el `.enc` y anotar la fecha de la rotación (hace falta para retirar la antigua).
4. Desplegar (abajo).

No deshacer una rotación borrando la clave nueva, porque invalidaría lo firmado desde entonces: cambiar el orden de la lista para que firme otra.

### 2. Desplegar el cambio (en el VPS, raíz del repo)
```bash
git pull --ff-only
(umask 077; sops --decrypt --input-type dotenv --output-type dotenv secrets/prod.env.enc > compose/.env)
# El .enc no sabe qué versión hay desplegada: restaurar el tag antes de levantar nada.
sed -i "s|^API_TAG=.*|API_TAG=$(cat .deploy/deployed_tag)|" compose/.env
docker compose --project-directory compose -f compose/docker-compose.yml up -d api worker   # recrea los contenedores
docker compose --project-directory compose -f compose/docker-compose.yml ps api worker      # api healthy, worker running
```
`restart` no sirve (no relee el entorno). No se usa `deploy.sh` con el mismo tag porque sobrescribiría la versión anterior que usa `rollback.sh`. Si `api` o `worker` no arrancan, el log indica la entrada mal formada sin mostrar las claves.

Comprobar: pedir un QR nuevo y ver que la última parte del token (la firma) empieza por el `kid` nuevo.

### 3. Retirar la clave antigua
- **QR dinámico**: dura 90 s; no condiciona la retirada.
- **QR estático e impresos (PDF)**: **no tienen vida máxima** (duran lo que el ticket, que puede no caducar). Retirar la clave invalida los impresos firmados con ella.

La clave antigua se retira cuando no queden tickets activos emitidos antes de la rotación (como superusuario, que no está sujeto a RLS):
```bash
docker compose --project-directory compose -f compose/docker-compose.yml exec -T postgres psql -U postgres -d autoqr -c \
  "SELECT count(*) AS activos, count(*) FILTER (WHERE expires_at IS NULL) AS sin_caducidad, max(expires_at) AS ultima_caducidad
     FROM tickets WHERE status = 'active' AND (expires_at IS NULL OR expires_at > now()) AND granted_at < '2027-01-01T00:00:00Z'"   # fecha de la rotación
```
Si quedan (p. ej. tickets sin caducidad), hay que elegir entre conservar la clave en la lista (no cuesta nada) o retirarla avisando antes: basta con que el titular vuelva a descargar el PDF o a abrir el QR estático, que se firma con la clave activa (no hace falta regenerar la versión). Un canje revertido devuelve el ticket a activo: su impreso antiguo también dependería de la clave retirada.

Para retirarla: quitar su entrada de la lista y repetir el paso 2.

### Filtración de una clave (urgente)
Quien tenga la clave puede fabricar QR válidos de cualquier ticket cuyo identificador conozca. No hay solape: poner la nueva al principio y **quitar la filtrada en el mismo cambio**, y desplegar. Se invalidan todos los impresos firmados con ella (avisar a las organizaciones; se descargan de nuevo) y los QR dinámicos en pantalla (la app pide otro). Revisar después los canjes del periodo sospechoso.

## Claves VAPID (Web Push)
Identifican a nuestro servidor ante los servicios push de los navegadores; no hay cuentas de terceros. Detalle en `valeQR-api/docs/push.md`.

### Generar
En la máquina del operador, desde `valeQR-api` (`pnpm exec web-push generate-vapid-keys`) o con la imagen (`docker run --rm ghcr.io/gonzalodiazcanavate/valeqr-api:‹tag› node node_modules/web-push/src/cli.js generate-vapid-keys`). Editar `secrets/prod.env.enc` (comando «editar en el sitio») y rellenar:

```bash
VAPID_PUBLIC_KEY=‹Public Key›
VAPID_PRIVATE_KEY=‹Private Key›
VAPID_SUBJECT=mailto:‹buzón de contacto del operador›
```
Desplegar como en el [paso 2 de la rotación de QR](#2-desplegar-el-cambio-en-el-vps-raíz-del-repo) (`up -d api worker`). Comprobar que `GET /v1/app-config` devuelve `vapid_public_key` y que el log del `worker` no dice «push inactivo». Si el par no casa o falta `VAPID_SUBJECT`, `worker` no arranca y lo dice en el log sin mostrar las claves.

### Rotar
Solo ante filtración o necesidad real: **rotar invalida todas las suscripciones** y cada navegador tiene que volver a suscribirse (la web lo hace al abrirse; T124).
1. Generar un par nuevo y sustituir `VAPID_PUBLIC_KEY` y `VAPID_PRIVATE_KEY`; desplegar.
2. Borrar las suscripciones antiguas, que ya no sirven y la API no borra sola (responden 401/403). Antes de que los clientes vuelvan a abrir la web:
   ```bash
   docker compose --project-directory compose -f compose/docker-compose.yml exec -T postgres psql -U postgres -d autoqr -c 'DELETE FROM push_devices'
   ```
