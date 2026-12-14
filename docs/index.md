# Índice de funcionalidades — `valeQR-infra`

| Funcionalidad | Resumen | Requisitos | Documento de contexto |
|---|---|---|---|
| Stack de producción y dev | Compose (Postgres, API, worker pg-boss; Caddy en proyecto aparte; Mailpit en dev), roles de BD, redes, límites | RNF-DISP-01, RNF-COST-01, RNF-SEC-03 | [stack.md](stack.md) |
| Despliegue y rollback | Deploy de API (migrar → arrancar → comprobar), web atómica (script y workflow manuales), rollback, workflows | RNF-DISP-02 | [deploy.md](deploy.md) |
| Backups y restauración | Copias cifradas con age, WAL continuo y PITR con pgBackRest (sin activar), pruebas de restauración con invariantes | RNF-DUR-01..03 | [backups.md](backups.md) |
| Staging | Segundo stack en el mismo VPS (BD y claves propias), despliegue desde `snapshot` | RNF-DISP-02 | [staging.md](staging.md) |
| Secretos | sops + age, qué va dónde, rotación (incluidas las claves de firma de QR) | RNF-SEC-03 | [secrets.md](secrets.md) |
| Preparación del VPS | Runbook de bootstrap y endurecimiento | RNF-SEC-01 | [vps-bootstrap.md](vps-bootstrap.md) |

## Pendiente (aún sin documento de contexto)

Monitorización (Uptime Kuma, Sentry), disparo automático del despliegue de la web (necesita la CI de `app`; ver [deploy.md](deploy.md#web)), firewall como código.

## Reglas del índice

- Todo documento de `docs/` debe estar listado aquí (lo verifica `scripts/docs-check.mjs`).
- Al añadir una funcionalidad nueva, añade su fila en el mismo PR.
