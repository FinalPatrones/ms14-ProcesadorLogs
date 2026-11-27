# ms14 — Procesador de logs

Microservicio de **Acciones UD**, plataforma web de day trading del proyecto final de *Diseño Arquitectural de Software y Patrones* (Universidad Distrital).

| Campo | Valor |
|---|---|
| ID | ms14 |
| Dominio | Transparencia |
| Lenguaje / framework | Perl · Mojolicious |
| Almacenamiento | db15 logs planos (lectura) · db07 Loki (lectura) · db06 Elasticsearch (`logs-*`, escritura) |
| Contratos | [contratos.md](contratos.md) (borrador) |
| Estado | Esqueleto de la tubería (filtros **parsear** y **normalizar**) sobre db15 — tarea S5-14 |

## Qué hace

Implementa el patrón **tubería y filtro** sobre los logs técnicos: los toma de Loki (o de los archivos diarios), los transforma por etapas y los indexa en Elasticsearch para monitoreo, optimización y prevención de fraude técnico.

- Lectura de los logs del día desde Loki (LogQL) o directamente desde los archivos planos de db15.
- Filtro **parsear**: expresiones regulares según el formato de cada servicio.
- Filtro **normalizar**: esquema común (hora, servicio, nivel, usuario, traceId, evento).
- Filtro **enriquecer**: rol, mercado, sector y datos de contexto.
- Filtro **clasificar**: errores, accesos y rendimiento.
- Detección de patrones técnicos (accesos no autorizados repetidos, latencias altas, errores en ráfaga) y publicación de `AlarmaTecnica`.
- Indexación en Elasticsearch (`logs-*`) con identificador determinista por línea.
- Ejecución diaria por lotes y reproceso de un día puntual.

## Para qué lo hace

Cada microservicio escribe logs en su propio formato y lenguaje. Sin un procesamiento común no se pueden buscar errores entre servicios, medir latencias ni detectar patrones como accesos no autorizados repetidos. ms14 convierte esos logs heterogéneos en un índice único y consultable, y avisa cuando detecta un problema técnico. Además **muestra explícitamente el patrón tubería y filtro** dentro de la arquitectura. Los logs sirven para operar y optimizar; la evidencia legal proviene de los eventos de ms09.

## Cómo lo hace

**Stack previsto**

- Perl con **Mojolicious** para los 3 endpoints de administración y `Mojo::UserAgent` para consultar Loki.
- Expresiones regulares nativas del lenguaje para los parsers.
- Módulos de CPAN para JSON y Elasticsearch (por ejemplo `Search::Elasticsearch`) y un cliente AMQP para publicar `AlarmaTecnica`.

**Tubería**

```
db15 / db07 ──► parsear ──► normalizar ──► enriquecer ──► clasificar ──► indexar (db06 logs-*)
                                                              │
                                                              └──► detectar patrones ──► AlarmaTecnica (inf02)
```

- Cada filtro es un módulo independiente con la misma interfaz (recibe una línea o registro, devuelve uno o ninguno), se prueba por separado y se activa, desactiva u ordena desde `/admin/tuberia/filtros`.
- Un formato de log nuevo es un filtro nuevo en la cadena, no un cambio en los existentes.
- El identificador determinista por línea (por ejemplo, hash de servicio + archivo + número de línea) hace que **reprocesar un día no duplique documentos**.

**Origen de los logs:** cada ms# escribe un archivo diario `{servicio}-AAAA-MM-DD.log` en `/srv/acciones-ud/logs/{servicio}/` (db15). inf03 (Grafana Alloy) los envía a Loki (db07).

**Datos**

| Almacén | Contenido |
|---|---|
| db15 | archivos planos diarios (lectura) |
| db07 · Loki | logs crudos (lectura mediante LogQL) |
| db06 · `logs-*` | logs normalizados (escritura) |

**Eventos**

- Publica: `AlarmaTecnica` (`/soporte`).

**Principios de diseño**

| Principio | Qué facilita |
|---|---|
| Tubería y filtro | Cada etapa es independiente, reemplazable y se prueba por separado. |
| Composición sobre modificación | Un formato nuevo es un filtro nuevo. |
| Procesamiento por lotes idempotente | Reprocesar un día no duplica documentos. |
| Observabilidad separada de la evidencia | Los logs sirven para operar; la evidencia legal es de ms09. |

## Estado de implementación (S5-14)

Esqueleto de la tubería con los **dos primeros filtros** sobre db15. Se adelanta
el riesgo de S6-10 (Perl es nuevo para el equipo).

**Implementado**

| Componente | Archivo | Qué hace |
|---|---|---|
| Interfaz de filtro | `lib/ProcesadorLogs/Pipeline/Filtro.pm` | Contrato común: `procesar($registro)` devuelve un registro o `undef`. |
| Filtro 1 · parsear | `lib/ProcesadorLogs/Pipeline/Parsear.pm` | Extrae campos crudos con una regex por formato de servicio (`kv`, `java`, `acceso`). |
| Filtro 2 · normalizar | `lib/ProcesadorLogs/Pipeline/Normalizar.pm` | Lleva el crudo al esquema común (hora, servicio, nivel, usuario, traceId, evento) + id determinista. |
| Orquestador | `lib/ProcesadorLogs/Pipeline.pm` | Encadena los filtros y procesa un día de db15 (`procesar_dia`). |
| Endpoints | `lib/ProcesadorLogs/Controller/Tuberia.pm` | `POST /admin/tuberia/ejecutar?fecha=` y `GET /admin/tuberia/estado`. |

Cada filtro es independiente y se prueba por separado. Un formato de servicio
nuevo es una entrada más en el catálogo de regex de `Parsear.pm`, sin tocar los
existentes.

**Formatos de log reconocidos**

| id | Servicios de ejemplo | Línea de muestra |
|---|---|---|
| `kv` | ms04 | `… level=INFO svc=ms04 user=u1001 trace=abc123 evento=OrdenCreada msg="…"` |
| `java` | ms01, ms06 | `2026-11-04 09:15:30.120  INFO 1 --- [ms01] [trace=abc123] u1001 : UsuarioRegistrado …` |
| `acceso` | ms03, gateway | `2026-11-04T09:15:30Z INFO ms03 u1001 trace=abc123 GET /cotizaciones/AAPL 200 12ms` |

**Esquema común de salida** (lo que consumirán los filtros de S6-10 y la escritura a db06):

```json
{ "id": "<sha1 determinista>", "hora": "2026-11-04T09:15:30.123Z",
  "servicio": "ms04", "nivel": "INFO", "usuario": "u1001",
  "traceId": "abc123", "evento": "OrdenCreada" }
```

**Desde S6-10b (AUD-207, 15-nov):** filtros *enriquecer* y *clasificar*, escritura en
db06 (`logs-AAAA.MM.DD`, sin duplicar), ráfagas de errores, publicación de `AlarmaTecnica`
en inf02 `/soporte` (outbox en el estado, db22) y ejecución automática cada 15 min. La
fuente por defecto es db15; db07 Loki queda como opción (`MS14_FUENTE=loki`) mientras la
observabilidad siga apagada en la VPS. Falta `GET · PUT /admin/tuberia/filtros`.

| Variable | Defecto | Uso |
|---|---|---|
| `ELASTICSEARCH_URL`, `_USER`, `_PASSWORD` | — (inactivo) | db06; las escribe inf05 en `ms14.datos.env` |
| `RABBITMQ_URL_SOPORTE` | — (inactivo) | inf02 `/soporte`; idem |
| `MS14_ESTADO` | `/tmp/ms14-estado.json` | estado y outbox; en producción `/var/lib/ms14/estado.json` (db22) |
| `MS14_CADA_SEGUNDOS` | 900 en producción, 0 fuera | ejecución automática del día en curso |
| `MS14_RAFAGA_ERRORES`, `MS14_RAFAGA_SEGUNDOS` | 10, 300 | umbral de ráfaga |
| `MS14_UMBRAL_ERRORES`, `MS14_UMBRAL_DESCARTADAS`, `MS14_MINIMO_LINEAS` | 10, 50, 20 | alarmas por día |
| `MS14_FUENTE`, `MS14_LOKI_URL` | db15, `http://db07:3100` | fuente de las líneas |

### Pruebas

Las pruebas van por filtro, con líneas reales de ejemplo de cada servicio
(incluidos casos raros: líneas en blanco y basura), más una prueba de
integración de un día con 3 servicios.

| Archivo | Cubre |
|---|---|
| `Test/parsear.t` | Filtro parsear con líneas de ms01, ms03 y ms04 + casos raros. |
| `Test/normalizar.t` | Esquema común, niveles, fecha ISO-8601 e idempotencia del id. |
| `Test/pipeline.t` | Procesa un día de 3 servicios y produce registros normalizados (criterio de terminado). |
| `Test/endpoints.t` | `ejecutar` y `estado` sobre los logs de ejemplo. |

Como el equipo trabaja en Windows sin Perl local, las pruebas se corren en el
contenedor oficial `perl:5.42-slim` (el mismo del `Dockerfile`):

```bash
docker run --rm -v "${PWD}:/app" -w /app perl:5.42-slim \
  sh -c "cpanm --notest --quiet --installdeps . && prove -l Test"
```

Última corrida: **143 pruebas en 5 archivos, todas verdes**.

Los logs de ejemplo viven en `Test/fixtures/logs/{servicio}/{servicio}-2026-11-04.log`
y replican el layout de db15 (`/srv/acciones-ud/logs/{servicio}/`).

## Pendientes

- Filtros *enriquecer* y *clasificar*, salida a db06 y `AlarmaTecnica` (S6-10).
- Acordar con cada servicio el formato de log definitivo; hoy se reconocen tres
  formatos de ejemplo (`kv`, `java`, `acceso`) y las regex deben probarse con
  líneas reales de producción.
- Alternativa de no construir: Logstash o Vector implementan tuberías de filtros
  listas para usar. Un ms14 propio se justifica para mostrar el patrón de forma
  explícita.

## Ejecución local

Esqueleto generado con `mojo generate app ProcesadorLogs` (Mojolicious 9.50, Perl 5.42).

```bash
cpanm --installdeps .                    # instala dependencias de cpanfile
prove -l Test                            # pruebas
perl script/procesador_logs daemon       # levanta el servicio en http://localhost:3000
```

Requiere Perl 5.16 o superior.

## Referencias

- Catálogo de arquitectura, sección 5.4, y `patrones-arquitectonicos.md` (tubería y filtro).
- [contratos.md](contratos.md)

## Licencia

Software propietario. © 2026 Daniel Mateo Ballesteros Molina, Carlos Alberto Barriga Gamez, Laura Culma y Alejandro Nuñez. Todos los derechos reservados.

No se permite usar, copiar, modificar, distribuir ni desplegar este código sin autorización escrita de los titulares. El docente y los evaluadores de la Universidad Distrital pueden consultarlo y ejecutarlo para revisarlo y calificarlo. Las dependencias de terceros conservan sus propias licencias. Las condiciones completas están en [`LICENSE`](LICENSE).
