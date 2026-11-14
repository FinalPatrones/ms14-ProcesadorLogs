package ProcesadorLogs::Pipeline::Parsear;
use Mojo::Base 'ProcesadorLogs::Pipeline::Filtro', -signatures;

use Mojo::JSON qw(decode_json);

# Filtro 1 de la tubería: PARSEAR.
#
# Toma una línea plana de db15 (/srv/acciones-ud/logs/{servicio}/{servicio}-AAAA-MM-DD.log)
# y extrae sus campos crudos con una expresión regular por formato de servicio.
#
# El registro de ENTRADA que espera este filtro:
#   {
#     servicio => 'ms04',          # deducido del nombre de archivo / carpeta (db15)
#     archivo  => 'ms04-2026-11-04.log',
#     linea_nro => 42,             # número de línea (1-based) dentro del archivo
#     linea     => '2026-11-04T...' # texto crudo de la línea
#   }
#
# El registro de SALIDA añade 'crudo' (hash con los campos extraídos) y 'formato'
# (el id del formato que acertó). Si ninguna regex casa, devuelve undef y la línea
# se contabiliza como no parseable.
#
# Cada formato es independiente: agregar el formato de un servicio nuevo es añadir
# una entrada a %FORMATOS, no tocar los existentes (composición sobre modificación).

# Marca de tiempo ISO-8601: 2026-11-04T09:15:30.123Z  o  2026-11-04 09:15:30
my $TS      = qr/\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?/;
my $NIVELES = qr/TRACE|DEBUG|INFO|WARN|WARNING|ERROR|CRITICAL|FATAL/;

# Catálogo de formatos conocidos. El orden importa: se prueban de arriba a abajo
# y gana el primero que case. Cada captura nombrada alimenta el hash 'crudo'.
#
# Convención de nombres de captura (antes de normalizar):
#   ts, nivel, servicio, usuario, trace, evento, mensaje, metodo, ruta, estado, ms
my %FORMATOS = (

  # Formato JSON-ish de una línea: clave=valor separados por espacios.
  # Ej: 2026-11-04T09:15:30.123Z level=INFO svc=ms04 user=u123 trace=abc evento=OrdenCreada msg="..."
  kv => qr/
    ^\s*
    (?<ts>$TS)\s+
    (?=.*\blevel=)            # debe traer level=  (distingue de otros formatos)
    (?:\S+\s+)*?              # pares clave=valor en cualquier orden
    .*$
  /x,

  # Formato tipo "logfmt" común en Java/Spring (ms01, ms04, ms06):
  # 2026-11-04 09:15:30.123  INFO 1 --- [ms04] [trace=abc] u123 : OrdenCreada detalle...
  java => qr/
    ^\s*
    (?<ts>$TS)\s+
    (?<nivel>TRACE|DEBUG|INFO|WARN|ERROR|FATAL)\s+
    .*?\[(?<servicio>ms\d{2})\]\s*
    (?:\[trace=(?<trace>[^\]]+)\]\s*)?
    (?:(?<usuario>u\w+)\s*)?
    :\s*
    (?<evento>\S+)
    (?:\s+(?<mensaje>.*))?
    $
  /x,

  # Formato de acceso HTTP (gateway / servicios Go, Node):
  # 2026-11-04T09:15:30Z INFO ms03 u123 trace=abc GET /cotizaciones/AAPL 200 12ms
  acceso => qr/
    ^\s*
    (?<ts>$TS)\s+
    (?<nivel>TRACE|DEBUG|INFO|WARN|ERROR|FATAL)\s+
    (?<servicio>ms\d{2})\s+
    (?<usuario>\S+)\s+
    trace=(?<trace>\S+)\s+
    (?<metodo>GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS)\s+
    (?<ruta>\S+)\s+
    (?<estado>\d{3})\s+
    (?<ms>\d+)ms\s*
    $
  /x,

  # Formatos reales de db15 (14-nov, S6-22). Cada uno es el formato por defecto del
  # framework de varios servicios, así que no hace falta tocar sus logs.

  # Spring Boot 4 (ms01, ms04, ms06): la aplicación va entre corchetes con su nombre.
  # 2026-11-14T00:14:23.331Z  INFO 1 --- [ms01-identidad-perfil] [main] o.s.b.Clase : mensaje
  spring => qr/
    ^\s*
    (?<ts>$TS)\s+
    (?<nivel>$NIVELES)\s+
    \d+\s+---\s+
    \[(?<aplicacion>[^\]]*)\]\s+
    \[\s*(?<hilo>[^\]]*)\]\s+
    (?<logger>\S+)\s*:\s*
    (?<mensaje>.*)
    $
  /x,

  # log\/slog de Go en texto (ms03, ms13): time=... level=INFO msg="..." clave=valor
  slog => qr/
    ^\s*
    time=(?<ts>$TS)\s+
    level=(?<nivel>\w+)
    (?:\s.*)?$
  /x,

  # Gunicorn (Django: ms02, ms09, ms10, ms12): [2026-11-14 00:14:22 +0000] [1] [INFO] mensaje
  gunicorn => qr/
    ^\s*
    \[(?<ts>\d{4}-\d{2}-\d{2}\ \d{2}:\d{2}:\d{2})\ (?:[+-]0000|Z)\]\s+
    \[\d+\]\s+
    \[(?<nivel>$NIVELES)\]\s+
    (?<mensaje>.*)
    $
  /x,

  # logging de Python (consumidores y publicadores): 2026-11-14 00:15:32,323 INFO modulo mensaje
  python => qr/
    ^\s*
    (?<ts>\d{4}-\d{2}-\d{2}\ \d{2}:\d{2}:\d{2}),\d{3}\s+
    (?<nivel>$NIVELES)\s+
    (?<logger>\S+)\s+
    (?<mensaje>.*)
    $
  /x,
);

# Orden de prueba: gana el primero que case.
my @ORDEN = qw(java acceso kv spring slog gunicorn python);

sub new ($class, %args) {
  my $self = $class->SUPER::new(%args);
  $self->id('parsear')     unless defined $self->id;
  $self->nombre('Parsear') unless defined $self->nombre;
  return $self;
}

sub procesar ($self, $registro) {
  my $linea = $registro->{linea} // '';

  # Líneas en blanco o solo espacios: se descartan silenciosamente.
  return undef if $linea =~ /^\s*$/;

  for my $formato (@ORDEN) {
    if (my %cap = _casar($FORMATOS{$formato}, $linea)) {
      $registro->{formato} = $formato;
      $registro->{crudo}   = $formato eq 'kv' || $formato eq 'slog'
        ? {_pares_kv($linea), %cap}    # además parte los pares clave=valor
        : \%cap;
      return $registro;
    }
  }

  # slog de Go en JSON (ms07): {"time":"...","level":"INFO","msg":"..."}
  if (my $json = _json($linea)) {
    $registro->{formato} = 'json';
    $registro->{crudo}   = $json;
    return $registro;
  }

  # Ninguna regex acertó: no parseable. La tubería lo cuenta como error de parseo.
  return undef;
}

# Aplica una regex con capturas nombradas y devuelve solo las que tienen valor.
sub _casar ($regex, $linea) {
  return () unless $linea =~ $regex;
  my %cap;
  while (my ($k, $v) = each %+) { $cap{$k} = $v if defined $v && length $v }
  return %cap;
}

# Una línea JSON con al menos hora y nivel; sus valores escalares quedan como campos crudos.
sub _json ($linea) {
  return undef unless $linea =~ /^\s*\{.*\}\s*$/;
  my $datos = eval { decode_json($linea) };
  return undef unless ref $datos eq 'HASH';
  my %crudo = map { $_ => $datos->{$_} } grep { defined $datos->{$_} && !ref $datos->{$_} } keys %$datos;
  return undef unless (defined $crudo{time} || defined $crudo{ts}) && defined($crudo{level} // $crudo{nivel});
  return \%crudo;
}

# Extrae pares clave=valor del formato kv, respetando valores entre comillas.
#   level=INFO svc=ms04 msg="orden creada"  ->  (level=>INFO, svc=>ms04, msg=>orden creada)
sub _pares_kv ($linea) {
  my %pares;
  while ($linea =~ /(\w+)=(?:"([^"]*)"|(\S+))/g) {
    $pares{$1} = defined $2 ? $2 : $3;
  }
  return %pares;
}

1;
