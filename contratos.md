# Contratos — ms14 Procesador de logs

> **Estado: borrador.** Solo se enuncian los endpoints y eventos que debe tener el servicio. Los esquemas de petición y respuesta, los códigos de error y el versionado se definirán durante el desarrollo.

**Convenciones de rutas**

- Las rutas `/admin/*` se exponen como `/api/<ruta>` a través de inf01 (Nginx) y requieren el JWT emitido por ms01 con rol administrador.

## Endpoints REST

| Método | Ruta | Acceso | Descripción |
|---|---|---|---|
| POST | `/admin/tuberia/ejecutar?fecha=AAAA-MM-DD` | JWT · `ADMINISTRADOR` | **Implementado:** procesa o reprocesa un día. 202 `{ejecucion_id, fecha, estado, alarmas}` · 400 `fecha_invalida` · 401 · 403. |
| GET | `/admin/tuberia/respaldos` | JWT · `ADMINISTRADOR` | **14-nov:** estado del último respaldo (db16 → db21) que el script de inf05 deja en `<logs>/respaldos/estado.json`: `{ disponible, fecha, terminadoEn, resultado (ok\|error), etapa, azure (si\|no\|error), cifrado, tamano, detalle, horasDesde, atrasado (> 26 h) }`; sin archivo, `disponible: false`. |
| GET | `/admin/tuberia/estado` | JWT · `ADMINISTRADOR` | **Implementado (S6-22):** última ejecución con detalle por servicio y nivel, historial y alarmas técnicas recientes. 404 `sin_ejecucion`. |
| GET, PUT | `/admin/tuberia/filtros` | JWT · administrador | Activa, desactiva u ordena filtros. |

> inf01 publica `/api/admin/tuberia/*` → ms14 (8114) con `auth_request`; ms14 exige `ADMINISTRADOR` en `X-Usuario-Roles` (401 sin `X-Usuario-Id`, 403 con otro rol).

### `GET /admin/tuberia/estado` (S6-22, AUD-211)

```json
{ "ejecucion_id": "ejec_20261105_20261114T013000Z", "fecha": "2026-11-05", "estado": "completada",
  "iniciada_en": "2026-11-14T01:30:00Z", "finalizada_en": "2026-11-14T01:30:01Z", "solicitada_por": "uuid",
  "lineas_procesadas": 1520, "documentos_indexados": 1310, "errores": 30, "continuaciones": 180,
  "niveles": { "INFO": 1200, "WARN": 80, "ERROR": 28, "FATAL": 2 },
  "servicios": { "ms09": { "lineas": 40, "ok": 36, "continuaciones": 4, "descartadas": 0, "niveles": { "INFO": 28, "ERROR": 12 } } },
  "alarmas": [ "…las de esta ejecución…" ],
  "historial": [ { "ejecucion_id": "…", "fecha": "2026-11-05", "estado": "completada", "lineas_procesadas": 1520,
                   "documentos_indexados": 1310, "errores": 30, "continuaciones": 180, "alarmas": 2, "iniciada_en": "…", "finalizada_en": "…",
                   "solicitada_por": "uuid" } ],
  "alarmas_recientes": [ { "tipo": "ERRORES_ALTOS", "severidad": "ALTA", "servicio": "ms09", "fecha": "2026-11-05",
                           "valor": 12, "umbral": 10, "mensaje": "ms09 registró 12 líneas ERROR/FATAL el 2026-11-05 (umbral 10).",
                           "detectada_en": "2026-11-14T01:30:01Z" } ],
  "umbrales": { "errores": 10, "descartadas": 50, "minimo_lineas": 20 } }
```

- `errores` son las líneas que no se pudieron leer (descartadas); los ERROR/FATAL de los servicios están en `niveles`.
- `continuaciones` (14-nov) son líneas sin hora que siguen a un registro: stack traces, banner de Spring, salida de las migraciones, líneas en blanco. Pertenecen al registro anterior y no cuentan como ilegibles. Una línea con hora y formato desconocido sí es ilegible.
- Formatos reconocidos: Spring Boot, `slog` (texto y JSON), logfmt (`level=` y `ts=`/`time=`), gunicorn, `logging` de Python, Mojolicious, GIN, NestJS (sin colores ANSI), nginx (combined y error), PostgreSQL, RabbitMQ, Redis, Elasticsearch (ECS) y MongoDB (JSON). Las horas sin zona se toman en UTC.
- Alarmas: `ERRORES_ALTOS` (ERROR + FATAL de un servicio ≥ `MS14_UMBRAL_ERRORES`, 10; `CRITICA` si hay FATAL) y `LINEAS_ILEGIBLES` (% de descartadas ≥ `MS14_UMBRAL_DESCARTADAS`, 50, con al menos `MS14_MINIMO_LINEAS`, 20). Se detectan para el panel; publicar `AlarmaTecnica` e indexar en db06 es S6-10b (AUD-207).
- El estado vive en `MS14_ESTADO` (`/tmp/ms14-estado.json`), compartido por los procesos del prefork; guarda las últimas 30 ejecuciones y 100 alarmas y se pierde al recrear el contenedor.

## Formato de entrada (acuerdo con todos los ms#)

| Elemento | Valor |
|---|---|
| Ubicación | `/srv/acciones-ud/logs/{servicio}/` (db15) |
| Archivo | `{servicio}-AAAA-MM-DD.log`, uno por servicio y por día |
| Campos mínimos esperados | hora, servicio, nivel, usuario, traceId, evento |
| Formatos reconocidos | `java` y `kv` (S5-14), `acceso` (HTTP), y desde S6-22 los reales de db15: `spring` (Spring Boot: ms01, ms04, ms06), `slog` y `json` (Go: ms03, ms07, ms13), `gunicorn` (Django: ms02, ms09, ms10, ms12) y `python` (logging: consumidores y publicadores). Nest (ms08), GIN, Rails (ms11) y nginx aún se descartan. |

## Esquema de salida (db06, índices `logs-*`)

Campos normalizados: hora, servicio, nivel, usuario, traceId, evento, rol, mercado, sector, clasificación (error, acceso, rendimiento). Identificador determinista por línea.

## Eventos publicados (RabbitMQ)

| Evento | Canal | Consumidores |
|---|---|---|
| `AlarmaTecnica` | `/soporte` | ms08 |

## Eventos consumidos

Ninguno.
