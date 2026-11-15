# Estado de los respaldos a Azure Blob (14-nov)

La administración (Integraciones, UI-ADM-08) debe mostrar si el respaldo nocturno llega a Azure
Blob (db21). El respaldo lo hace un timer de systemd de inf05 en la VM, fuera de los contenedores,
así que ningún servicio lo veía.

- inf05 (`feat/inf05/respaldos/estado-json`): `acciones-ud-respaldo` escribe, bien o mal,
  `/srv/acciones-ud/logs/respaldos/estado.json` (0644) con fecha, hora de fin, resultado, etapa,
  azure (`si`, `no`, `error`), cifrado, tamaño y detalle.
- ms14 ya monta `/srv/acciones-ud/logs` en solo lectura: `GET /admin/tuberia/respaldos` lo lee
  (ruta bajo `/admin/tuberia` para usar la de inf01) y agrega `horasDesde` y `atrasado` (> 26 h).
  La tubería ignora la carpeta `respaldos` porque no tiene archivos `respaldos-AAAA-MM-DD.log`.
- Misma autorización de la tubería (`Tuberia#autorizar`).

Verificación: `make calidad` en `perl:5.42-slim` (perl -c, Perl::Critic, perltidy, 327 pruebas,
cobertura 90,4 %) y Postman contra ms14 con un `estado.json` de ejemplo.
