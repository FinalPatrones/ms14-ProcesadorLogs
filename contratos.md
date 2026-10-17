# Contratos — ms14 Procesador de logs

> **Estado: borrador.** Solo se enuncian los endpoints y eventos que debe tener el servicio. Los esquemas de petición y respuesta, los códigos de error y el versionado se definirán durante el desarrollo.

**Convenciones de rutas**

- Las rutas `/admin/*` se exponen como `/api/<ruta>` a través de inf01 (Nginx) y requieren el JWT emitido por ms01 con rol administrador.

## Endpoints REST

| Método | Ruta | Acceso | Descripción |
|---|---|---|---|
| POST | `/admin/tuberia/ejecutar?fecha=` | JWT · administrador | Procesa o reprocesa un día. |
| GET | `/admin/tuberia/estado` | JWT · administrador | Última ejecución, líneas procesadas y errores. |
| GET, PUT | `/admin/tuberia/filtros` | JWT · administrador | Activa, desactiva u ordena filtros. |

> En la tabla de enrutamiento de inf01 todavía no hay una ruta pública hacia ms14. Hay que definirla (por ejemplo `/api/logs/admin/...`).

## Formato de entrada (acuerdo con todos los ms#)

| Elemento | Valor |
|---|---|
| Ubicación | `/srv/acciones-ud/logs/{servicio}/` (db15) |
| Archivo | `{servicio}-AAAA-MM-DD.log`, uno por servicio y por día |
| Campos mínimos esperados | hora, servicio, nivel, usuario, traceId, evento (por definir el formato exacto de línea) |

## Esquema de salida (db06, índices `logs-*`)

Campos normalizados: hora, servicio, nivel, usuario, traceId, evento, rol, mercado, sector, clasificación (error, acceso, rendimiento). Identificador determinista por línea.

## Eventos publicados (RabbitMQ)

| Evento | Canal | Consumidores |
|---|---|---|
| `AlarmaTecnica` | `/soporte` | ms08 |

## Eventos consumidos

Ninguno.
