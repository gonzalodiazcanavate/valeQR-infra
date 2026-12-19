# Backups y restauración

- **Repo**: valeQR-infra · **Requisitos**: RNF-DUR-01..03
- Objetivo del proyecto: RPO ≤ 15 min, RTO ≤ 4 h (`valeQR-docs/docs/04`).

## Estado actual (importante)
**Decisión D124 (2026-12-18): sin bucket S3 ni pgBackRest.** Las copias viven **solo en el VPS**.
| Capa | Estado | RPO |
|---|---|---|
| `pg_dump` lógico cifrado (age), diario, en `/srv/autoqr/backups` con retención de 30 días | **Activo en el VPS** (cron 03:15 UTC; `scripts/backup.sh`, `restore-test.sh`) | ≤ 24 h |
| WAL continuo + copias base con pgBackRest a S3 | **Descartado** (código y runbook de abajo se conservan, inactivos con `PG_ARCHIVE_MODE=off`) | — |

**Consecuencia**: si se pierde el VPS se pierden también las copias, y el RPO real es ≤ 24 h (no 15 min). Mejora futura opcional: `rsync` nocturno de `/srv/autoqr/backups` a otra máquina (ya están cifradas con age) o `BACKUP_RCLONE_REMOTE`. El disco (40 GB) se vigila con `host-check.sh` (`DISK_MAX_PERCENT`, 80 % por defecto, cubre `/` y los datos de Docker; las copias están en `/`).

## Copia diaria (`scripts/backup.sh`)
- `pg_dump -Fc` como superusuario del contenedor (RLS forzada impide volcar con el propietario) → cifrado con `age` para `BACKUP_AGE_RECIPIENT` → `${BACKUP_DIR}/autoqr-<UTC>.dump.age`.
- Si `BACKUP_RCLONE_REMOTE` está definido, sube la copia (almacenamiento UE, fuera del VPS). Retención local `BACKUP_RETENTION_DAYS`. Opcional `BACKUP_PING_URL` para monitorizar que se ejecuta.
- Cron del VPS (instalado desde 2026-12-18 en el VPS de producción; primera copia creada, **restauración aún no probada**): `15 3 * * * cd /opt/valeQR-infra && scripts/backup.sh >>/var/log/autoqr-backup.log 2>&1`.
- Solo existe la **clave pública** en el servidor. La privada se guarda aparte (gestor de contraseñas + copia impresa); sin ella las copias son irrecuperables.

## Prueba de restauración (`scripts/restore-test.sh`)
```bash
AGE_IDENTITY=/ruta/clave-privada.txt scripts/restore-test.sh autoqr-<fecha>.dump.age
```
Levanta un PostgreSQL temporal, restaura y verifica invariantes: migraciones presentes, 4 triggers append-only, RLS forzada en las 15 tablas, sin auto-canjes, sin tickets canjeados sin registro. **Hacer al menos trimestralmente** y tras cualquier cambio del esquema de backups. Probado con una base vacía; repetir con datos reales en el piloto.

## Restaurar en producción desde un volcado (resumen)
Solo si no hay repositorio pgBackRest utilizable (pierde lo posterior a la copia). 1. Parar `api`. 2. Crear BD vacía y restaurar: `age -d -i clave.txt copia.age | docker compose exec -T postgres pg_restore -U postgres -d autoqr --no-owner`. 3. Aplicar migraciones pendientes. 4. Arrancar `api` y comprobar `/readyz`. Runbook detallado pendiente de la primera prueba en VPS.

## WAL continuo y PITR (pgBackRest) — descartado (D124)
Se conserva por si se reabre la decisión; no está activo ni hace falta para operar.

### Cómo está montado
- Imagen `valeqr-postgres:17-pgbackrest` (`compose/postgres/`): `postgres:17-alpine` más pgBackRest y socat. Se construye en el servidor (`deploy.sh`); la usan `postgres` y los relés.
- PostgreSQL archiva cada segmento de WAL (`archive_command`); `archive_timeout=300` fuerza uno cada 5 min aunque haya poca actividad.
- **Red**: PostgreSQL sigue solo en `db` (sin salida). `s3-relay` responde en `db` al nombre del endpoint S3 y reenvía a `s3-egress`, que está fuera de `db` y sale a internet. Son relés TCP: TLS va de PostgreSQL al proveedor, con verificación del certificado. api y worker (también en `db`) resolverían igualmente ese nombre al relé.
- Repositorio en S3 cifrado por pgBackRest (AES-256-CBC) antes de salir del servidor, comprimido con zstd.
- Retención: `PGBACKREST_RETENTION_DAYS` (14): se puede volver a cualquier instante de ese periodo (con copia completa semanal se llegan a guardar hasta unos 21 días).
- Apagado por defecto. **Staging nunca archiva** (lo fuerza `compose/staging/override.yml`); dev no lo usa.
- A diferencia de las copias `age`, el VPS **sí puede leer** este repositorio (tiene la contraseña y las claves S3). Quien comprometa el VPS puede también borrarlo: activar versionado en el bucket (ver abajo) y mantener el volcado `age` en otro destino con otras credenciales.

### Activación (operador, una vez)
1. Crear un bucket privado en la UE, en un proveedor distinto del VPS o al menos en otro centro de datos, con **versionado** y una regla que borre las versiones antiguas a los 30 días. Crear una clave limitada a ese bucket.
2. `openssl rand -hex 32` para `PGBACKREST_CIPHER_PASS`. **Guardarla fuera del VPS** (gestor de contraseñas y copia impresa, como la clave `age`): sin ella el repositorio es irrecuperable. No cambiarla después.
3. Rellenar en `compose/.env` las variables `PGBACKREST_*` ([prod.env.example](../compose/prod.env.example)), poner `PG_ARCHIVE_MODE=on` y volver a cifrar `secrets/prod.env.enc` ([secrets.md](secrets.md)).
4. En el VPS (reinicia PostgreSQL: unos segundos de corte):
   ```bash
   scripts/pgbackrest.sh init          # crea el repositorio y comprueba que llega el WAL
   scripts/pgbackrest.sh backup full   # sin copia base no hay nada que restaurar
   ```
   Hacer los dos seguidos: con el archivado activo y sin repositorio, el WAL se acumula en disco.
5. Cron:
   ```
   0 2 * * 0    cd /opt/valeQR-infra && scripts/pgbackrest.sh backup full >>/var/log/autoqr-pgbackrest.log 2>&1
   0 2 * * 1-6  cd /opt/valeQR-infra && scripts/pgbackrest.sh backup diff >>/var/log/autoqr-pgbackrest.log 2>&1
   */15 * * * * cd /opt/valeQR-infra && scripts/pgbackrest.sh check >>/var/log/autoqr-pgbackrest.log 2>&1
   ```
6. `PGBACKREST_PING_URL` en `.env` (monitor de tipo «latido»): es el aviso de que el archivado se ha roto.
7. Probar el PITR (abajo) antes de dar el RPO por cumplido, y repetirlo cada trimestre.

### Vigilar
`scripts/pgbackrest.sh info` muestra las copias, el último WAL archivado y los fallos. **Si el archivado falla, PostgreSQL no descarta WAL: lo acumula hasta llenar el disco y entonces se para.** Arreglar la causa (credenciales, bucket, relés: `docker compose -p autoqr logs postgres s3-relay s3-egress`). Si no se puede y el disco peligra: `PG_ARCHIVE_MODE=off` y `scripts/deploy.sh <tag>`; se pierde el PITR desde ese momento y al reactivarlo hay que hacer otra copia completa. No borrar nunca ficheros de `pg_wal` a mano. Al desactivar, los relés siguen en marcha hasta `docker rm -f autoqr-s3-relay-1 autoqr-s3-egress-1`.

### Probar la restauración a un instante (sin tocar producción)
En una máquina de confianza con Docker, con un `.env` que tenga las variables `PGBACKREST_*`:
```bash
ENV_FILE=compose/.env scripts/restore-test.sh --pitr                               # último WAL
ENV_FILE=compose/.env PITR_CHECK_SQL="SELECT count(*) FROM tickets" \
  scripts/restore-test.sh --pitr "2027-03-01 09:41:00+00"                          # justo antes de un incidente
```
Restaura en memoria (`PITR_TMPFS_SIZE`, 2 GB), sin archivar, y comprueba las mismas invariantes que con un volcado. El instante debe llevar zona horaria, ser posterior al final de la primera copia base y anterior al último WAL archivado.

### Recuperar producción (runbook)
1. Anotar el instante **en UTC**, justo antes del daño (logs, `audit_log`). Si el fallo sigue activo, parar ya `api` y `worker`.
2. Ensayarlo con `restore-test.sh --pitr` y `PITR_CHECK_SQL` hasta acertar el instante. **Todo lo posterior se pierde** (también canjes legítimos).
3. En el VPS: `scripts/pgbackrest.sh restore "2027-03-01 09:41:00+00"` (sin instante: hasta el último WAL). Pide confirmación, para la API y el worker, copia el estado actual al volumen `autoqr_pgdata-antes-<fecha>` (necesita ese espacio libre), restaura y espera a que termine la recuperación.
4. Revisar los datos. Lo revocado o cambiado después del instante vuelve atrás (sesiones, contraseñas, invitaciones, roles): ante un incidente de seguridad, cerrar las sesiones (`DELETE FROM sessions`) y revisar miembros. Los emails pendientes en la cola pueden reenviarse.
5. `scripts/deploy.sh <tag>` (migraciones, API y worker) y comprobar `/readyz`.
6. `scripts/pgbackrest.sh backup full`. Cuando todo esté verificado, borrar el volumen `-antes-` (contiene datos personales).

**VPS perdido**: preparar otro ([vps-bootstrap.md](vps-bootstrap.md)), recuperar `compose/.env` de `secrets/prod.env.enc` y ejecutar los pasos 3 (sin instante), 5 y 6.

### Ensayo local (2026-12-14)
Copia del repo en `$HOME`, proyecto `autoqr` desplegado con `deploy.sh`, y como S3 simulado `versity/versitygw` con un certificado propio válido solo para el nombre del endpoint (con un añadido de Compose que no se versiona: el S3 en la red `backup` y `PGBACKREST_REPO1_STORAGE_CA_FILE` en `postgres`; para `restore-test.sh`, `PITR_DOCKER_ARGS`). Comprobado: `init`, copia completa, borrado de 1000 filas, WAL archivado solo por `archive_timeout`, PITR al instante anterior (con `restore-test.sh --pitr` y con `pgbackrest.sh restore` sobre la «producción»), y `backup.sh` + `restore-test.sh` con volcado. **Sin probar**: un proveedor S3 real (estilo de URI, permisos, latencia), un VPS ni volúmenes de datos reales (RTO).
