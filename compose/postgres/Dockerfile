# PostgreSQL 17 + pgBackRest (archivado WAL y PITR, ver docs/backups.md). La usan `postgres` y `s3-relay`.
# Misma base que antes (el volumen de datos es compatible). Se construye en el servidor (deploy.sh).
FROM postgres:17-alpine
RUN apk add --no-cache pgbackrest socat
