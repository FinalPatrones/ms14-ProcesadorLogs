# ms14 — Procesador de logs

Microservicio de **Acciones UD**, plataforma web de day trading del proyecto final de *Diseño Arquitectural de Software y Patrones* (Universidad Distrital).

| Campo | Valor |
|---|---|
| ID | ms14 |
| Dominio | Transparencia |
| Lenguaje / framework | Perl · Mojolicious |
| Almacenamiento | db15 logs planos (lectura) · db07 Loki (lectura) · db06 Elasticsearch (`logs-*`, escritura) |
| Contratos | [contratos.md](contratos.md) (borrador) |
| Estado | Esqueleto del framework inicializado; sin lógica de negocio |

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

## Pendientes

- Alternativa de no construir: Logstash o Vector implementan tuberías de filtros listas para usar. Un ms14 propio se justifica para mostrar el patrón de forma explícita.

## Ejecución local

Esqueleto generado con `mojo generate app ProcesadorLogs` (Mojolicious 9.50, Perl 5.42).

```bash
cpanm --installdeps .                    # instala dependencias de cpanfile
prove -l t                               # pruebas
perl script/procesador_logs daemon       # levanta el servicio en http://localhost:3000
```

Requiere Perl 5.16 o superior.

## Referencias

- Catálogo de arquitectura, sección 5.4, y `patrones-arquitectonicos.md` (tubería y filtro).
- [contratos.md](contratos.md)
