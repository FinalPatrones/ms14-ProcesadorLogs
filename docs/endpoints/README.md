# Endpoints — ms14 Procesador de logs

Documentación de los endpoints del microservicio **ms14 · Procesador de logs** (dominio
*Transparencia* de *Acciones UD*). La especificación formal está en
[`openapi.yaml`](./openapi.yaml) (OpenAPI 3.0.3); este README la resume en lenguaje llano.

> **Estado: borrador.** Los esquemas del `openapi.yaml` son una propuesta a partir de
> [`../../contratos.md`](../../contratos.md), el [README del servicio](../../README.md) y
> el catálogo de arquitectura; se ajustarán durante el desarrollo.

## Qué hace el servicio

Implementa el patrón **tubería y filtro** sobre los logs técnicos: los lee de Loki (db07)
o de los archivos planos diarios (db15), los transforma por etapas y los indexa en
Elasticsearch (db06, índices `logs-*`). Detecta patrones técnicos y publica
`AlarmaTecnica`.

```
db15 / db07 ──► parsear ──► normalizar ──► enriquecer ──► clasificar ──► indexar (db06 logs-*)
                                                              │
                                                              └──► detectar patrones ──► AlarmaTecnica (inf02)
```

El procesamiento es por lotes, diario e **idempotente**: cada línea tiene un identificador
determinista, por lo que reprocesar un día no duplica documentos. Los endpoints son solo
de **administración** (operar y configurar la tubería); el procesamiento en sí corre por
lotes, no por petición de usuario final.

## Convenciones

- **Rutas `/admin/*`:** se exponen como `/api/<ruta>` a través de inf01 (Nginx) y
  **requieren JWT con rol administrador** (`Authorization: Bearer <token>`).
- La ruta pública exacta hacia ms14 en inf01 **está por definir**; propuesta:
  `/api/logs/admin/...`.

## Resumen de endpoints

| Método | Ruta | Acceso | Descripción |
|---|---|---|---|
| POST | `/admin/tuberia/ejecutar?fecha=` | JWT · administrador | Procesa o reprocesa un día. |
| GET | `/admin/tuberia/estado` | JWT · administrador | Última ejecución, líneas procesadas y errores. |
| GET · PUT | `/admin/tuberia/filtros` | JWT · administrador | Activa, desactiva u ordena filtros. |

## Detalle

### POST `/admin/tuberia/ejecutar?fecha=AAAA-MM-DD`

Dispara el procesamiento por lotes de los logs de la fecha indicada. Si la fecha ya se
había procesado, la reprocesa sin duplicar documentos.

- **Query:** `fecha` (requerida, `AAAA-MM-DD`).
- **202 Accepted:** `{ "ejecucion_id", "fecha", "estado" }` (`estado: en_proceso`).
- **400:** fecha ausente o con formato inválido.

### GET `/admin/tuberia/estado`

Estado de la última ejecución (o de una fecha concreta).

- **Query opcional:** `fecha`. Sin ella, devuelve la última ejecución.
- **200:** `EstadoEjecucion` con `estado`
  (`en_proceso` | `completada` | `fallida`), `iniciada_en`, `finalizada_en`,
  `lineas_procesadas`, `documentos_indexados` y `errores`.
- **404:** no hay ejecución para esa fecha.

### GET · PUT `/admin/tuberia/filtros`

Configuración de los filtros de la tubería (parsear, normalizar, enriquecer, clasificar).

- **GET:** lista los filtros con `id`, `nombre`, `activo` y `orden`.
- **PUT:** reemplaza la configuración; permite activar/desactivar filtros y cambiar su
  orden de ejecución. Cuerpo: `{ "filtros": [ { id, activo, orden } ] }`. **200** devuelve
  la configuración resultante.

## Formato de entrada (acuerdo con todos los ms#)

| Elemento | Valor |
|---|---|
| Ubicación | `/srv/acciones-ud/logs/{servicio}/` (db15) |
| Archivo | `{servicio}-AAAA-MM-DD.log`, uno por servicio y por día |
| Campos mínimos | hora, servicio, nivel, usuario, traceId, evento (formato de línea por definir) |

## Esquema de salida (db06, índices `logs-*`)

Campos normalizados: hora, servicio, nivel, usuario, traceId, evento, rol, mercado, sector
y clasificación (`error`, `acceso`, `rendimiento`), con identificador determinista por
línea.

## Eventos

### Publicados (RabbitMQ)

| Evento | Canal | Consumidores |
|---|---|---|
| `AlarmaTecnica` | `/soporte` | ms08 |

Se publica al detectar patrones técnicos: accesos no autorizados repetidos, latencias
altas o errores en ráfaga.

### Consumidos

Ninguno.

## Autenticación

Todas las rutas requieren un **JWT válido emitido por ms01 con rol administrador** en
`Authorization: Bearer <token>`. Falta o token inválido → **401**; sin rol administrador →
**403**.

## Cómo visualizar el contrato

El archivo [`openapi.yaml`](./openapi.yaml) puede abrirse en cualquier visor de OpenAPI
(Swagger UI, Redoc o el editor de Swagger). El repositorio del frontend ya incluye los
recursos de Swagger UI en `FrontEnd/docs/swagger-ui`.

## Referencias

- [`../../contratos.md`](../../contratos.md) — borrador de contratos (endpoints y eventos).
- [`../../README.md`](../../README.md) — propósito, tubería y principios de diseño.
- Catálogo de arquitectura, sección 5.4 (ms14) y `patrones-arquitectonicos.md`
  (tubería y filtro).
