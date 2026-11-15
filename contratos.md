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
- Alarmas (cada una con `evento_id` determinista, `publicable` y `publicada`):
  - `RAFAGA_ERRORES` (S6-10b): al menos `MS14_RAFAGA_ERRORES` (10) líneas ERROR/FATAL de un servicio dentro de `MS14_RAFAGA_SEGUNDOS` (300) s; trae `desde`, `hasta` y `ventana_segundos`; `CRITICA` si hay un FATAL en la ventana, si no `ALTA`. **Se publica.**
  - `ERRORES_ALTOS`: ERROR + FATAL de un servicio en el día ≥ `MS14_UMBRAL_ERRORES` (10); `CRITICA` si hay FATAL. **Se publica.**
  - `LINEAS_ILEGIBLES`: % de descartadas ≥ `MS14_UMBRAL_DESCARTADAS` (50), con al menos `MS14_MINIMO_LINEAS` (20). Solo panel.
- `indexacion` (S6-10b): `{ activa, nuevos, repetidos, fallidos, indices, error? }`. `repetidos` son los que db06 ya tenía (reproceso).
- `publicacion` (S6-10b): `{ activa, encoladas, publicadas, pendientes, error? }`. `salida`: `{ pendientes, publicadas }` del outbox. `programacion`: `{ cada_segundos, ultima_programada }`.
- Cada ejecución lleva `origen`: `manual` (panel) o `programada` (cada `MS14_CADA_SEGUNDOS`, 900 en producción; 0 la apaga). La respuesta de `POST /ejecutar` agrega `indexados` y `publicadas`.
- El estado vive en `MS14_ESTADO`, compartido por los procesos del prefork: en producción el volumen db22 (`/var/lib/ms14/estado.json`); por defecto `/tmp/ms14-estado.json`. Guarda las últimas 30 ejecuciones, 100 alarmas (una por `evento_id`), la salida de eventos y los 2000 últimos `eventId` publicados.

## Formato de entrada (acuerdo con todos los ms#)

| Elemento | Valor |
|---|---|
| Ubicación | `/srv/acciones-ud/logs/{servicio}/` (db15) |
| Archivo | `{servicio}-AAAA-MM-DD.log`, uno por servicio y por día |
| Campos mínimos esperados | hora, servicio, nivel, usuario, traceId, evento |
| Formatos reconocidos | Ver `GET /admin/tuberia/estado` arriba (14-nov): Spring Boot, `slog`, JSON, logfmt, gunicorn, Python, Mojolicious, GIN, Nest, nginx, PostgreSQL, RabbitMQ, Redis, Elasticsearch y MongoDB. |
| Fuente | db15 por defecto (`ACCIONES_UD_LOGS`); db07 Loki con `MS14_FUENTE=loki` y `MS14_LOKI_URL` (etiqueta `servicio`, `query_range` paginado). |

## Esquema de salida (db06, índices `logs-AAAA.MM.DD`)

Plantilla `acciones-ud-logs` (patrón `logs-20*`, prioridad 500 para no chocar con `logs-*-*` de Elasticsearch, 1 shard, sin réplicas). `_id` = sha1(servicio | archivo | línea): con la operación `create` de `_bulk`, reprocesar un día no duplica (409 → `repetidos`). Usuario `ms14` de db06 con `create_doc` (append-only, como ms09).

```json
{ "@timestamp": "2026-11-05T00:16:01.000Z", "fecha": "2026-11-05", "servicio": "ms07", "componente": "ms07",
  "proceso": "trabajador", "tipo_componente": "microservicio", "dominio": "Mercado", "nivel": "ERROR",
  "categoria": "CONEXION", "formato": "json", "mensaje": "db05 no responde\n(continuaciones…)",
  "usuario": "…", "traceId": "…", "evento": "…", "http": { "estado": 503, "metodo": "GET", "ruta": "/x" },
  "origen": { "archivo": "ms07-2026-11-05.log", "linea": 2 } }
```

Los campos vacíos no se indexan. `categoria`: `SONDEO`, `HTTP_5XX`, `HTTP_4XX`, `CONEXION`, `BASE_DATOS`, `AUTENTICACION`, `PROVEEDOR_EXTERNO`, `RECURSOS`, `EXCEPCION`, `ARRANQUE` o `GENERAL` (gana la primera que case). `mensaje` incluye las continuaciones (stack traces), con tope de 8000 caracteres.

## Eventos publicados (RabbitMQ)

| Evento | Canal | Consumidores |
|---|---|---|
| `AlarmaTecnica` (E30) | `/soporte`, exchange `acciones.eventos`, clave `AlarmaTecnica` | ms08 (avisa a `ALARMAS_TECNICAS_DESTINOS`), ms09 |

```json
{ "eventId": "282becd8-6100-5a96-95cb-ba368222efa7", "tipo": "AlarmaTecnica", "version": 1, "productor": "ms14",
  "ocurridoEn": "2026-11-05T00:20:21Z", "componente": "ms09", "nivel": "ADVERTENCIA", "regla": "RAFAGA_ERRORES",
  "mensaje": "ms09 registró 12 errores entre las 00:20:10 y las 00:20:21 UTC del 2026-11-05 (umbral: 10 en 300 s).",
  "ocurrencias": 12, "ventanaSegundos": 300 }
```

- `nivel`: `CRITICA` si la alarma es crítica, si no `ADVERTENCIA`. `ocurrencias` y `ventanaSegundos` solo en `RAFAGA_ERRORES`.
- `eventId` determinista (UUID con forma de v5 sobre tipo, servicio, día y comienzo de la ráfaga): la misma alarma detectada en otra pasada no se vuelve a encolar.
- **Outbox en archivo:** ms14 no tiene base de datos; el evento se guarda en la salida del estado (db22) antes de publicarse y solo sale con el `basic.ack` (publisher confirms). Mensajes persistentes, `message_id` = `eventId`. Lo pendiente se reintenta en la siguiente ejecución.

## Eventos consumidos

Ninguno.
