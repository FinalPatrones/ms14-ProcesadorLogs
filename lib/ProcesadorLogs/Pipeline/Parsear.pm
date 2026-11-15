package ProcesadorLogs::Pipeline::Parsear;
use Mojo::Base 'ProcesadorLogs::Pipeline::Filtro', -signatures;

use Mojo::JSON qw(from_json);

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

  # Formatos de la infraestructura y de los servicios que faltaban (14-nov, muestras de
  # db15 en la VM de Azure). Los que no traen la hora en ISO la convierten en %AJUSTE.

  # logfmt con level= y ts= o time= en cualquier orden (Loki db07, Alloy inf03, Prometheus db18).
  # level=error ts=2026-11-14T00:15:56.505Z caller=manager.go:49 msg="write operation failed"
  logfmt => qr/
    ^(?=.*\blevel=(?<nivel>\w+))
    (?=.*\b(?:ts|time)=(?<ts>$TS))
  /x,

  # Mojolicious (ms14): [2026-11-14 00:15:31.86546] [9] [info] Worker 9 started
  mojo => qr/
    ^\s*
    \[(?<ts>\d{4}-\d{2}-\d{2}\ \d{2}:\d{2}:\d{2}(?:\.\d+)?)\]\s+
    \[\d+\]\s+
    \[(?<nivel>\w+)\]\s+
    (?<mensaje>.*)
    $
  /x,

  # PostgreSQL (db01): 2026-11-14 01:33:38.402 UTC [69] LOG:  checkpoint complete
  postgres => qr/
    ^\s*
    (?<ts>\d{4}-\d{2}-\d{2}\ \d{2}:\d{2}:\d{2}(?:\.\d+)?)\ UTC\s+
    \[\d+\]\s+
    (?<nivel>[A-Z]+\d?):\s+
    (?<mensaje>.*)
    $
  /x,

  # RabbitMQ (inf02): 2026-11-14 00:15:52.658948+00:00 [info] <0.10427.0> accepting AMQP connection
  rabbitmq => qr/
    ^\s*
    (?<ts>\d{4}-\d{2}-\d{2}\ \d{2}:\d{2}:\d{2}(?:\.\d+)?[+-]\d{2}:\d{2})\s+
    \[(?<nivel>\w+)\]\s+
    <[^>]*>\s+
    (?<mensaje>.*)
    $
  /x,

  # Redis (db04, db05): 1:M 13 Nov 2026 14:13:18.788 * Ready to accept connections tcp
  redis => qr/
    ^\s*
    \d+:[XCSM]\s+
    (?<dia>\d{1,2})\ (?<mes>[A-Z][a-z]{2})\ (?<anio>\d{4})\s+
    (?<hms>\d{2}:\d{2}:\d{2}(?:\.\d+)?)\s+
    (?<simbolo>[.\-*\#])\s+
    (?<mensaje>.*)
    $
  /x,

  # nginx, formato combined (frontend, inf01):
  # 172.19.0.1 - - [14/Nov/2026:12:56:44 +0000] "GET /wp-login.php HTTP/1.1" 200 2428 "-" "Mozilla/5.0"
  nginx => qr/
    ^\s*
    (?<ip>\S+)\s+\S+\s+\S+\s+
    \[(?<dia>\d{2})\/(?<mes>[A-Z][a-z]{2})\/(?<anio>\d{4}):(?<hms>\d{2}:\d{2}:\d{2})\s(?<zona>[+-]\d{4})\]\s+
    "(?<metodo>[A-Z]+)\s(?<ruta>\S+)[^"]*"\s+
    (?<estado>\d{3})\b
  /x,

  # Registro de errores de nginx: 2026/11/14 12:00:00 [error] 29#29: *1 connect() failed
  nginx_error => qr/
    ^\s*
    (?<anio>\d{4})\/(?<mesn>\d{2})\/(?<dia>\d{2})\s(?<hms>\d{2}:\d{2}:\d{2})\s+
    \[(?<nivel>\w+)\]\s+
    \d+\#\d+:\s*
    (?<mensaje>.*)
    $
  /x,

  # GIN (ms03, ms13): [GIN] 2026/11/14 - 20:56:41 | 200 |  184.1ms |  152.201.67.242 | GET      "/ws"
  gin => qr/
    ^\s*
    \[GIN\]\s+
    (?<anio>\d{4})\/(?<mesn>\d{2})\/(?<dia>\d{2})\s+-\s+(?<hms>\d{2}:\d{2}:\d{2})\s+\|\s*
    (?<estado>\d{3})\s+\|\s*
    (?<duracion>\S+)\s+\|\s*
    (?<ip>\S+)\s+\|\s*
    (?<metodo>[A-Z]+)\s+
    "(?<ruta>[^"]*)"
  /x,

  # NestJS (ms08), ya sin los códigos de color:
  # [Nest] 1  - 11/14/2026, 5:07:20 PM    WARN [BotTelegram] Lectura de Telegram falló
  nest => qr/
    ^\s*
    \[Nest\]\s+\d+\s+-\s+
    (?<mesn>\d{1,2})\/(?<dia>\d{1,2})\/(?<anio>\d{4}),\s+
    (?<hora12>\d{1,2}):(?<min>\d{2}):(?<seg>\d{2})\s+(?<ampm>AM|PM)\s+
    (?<nivel>LOG|WARN|ERROR|DEBUG|VERBOSE|FATAL)\s+
    (?:\[(?<logger>[^\]]+)\]\s*)?
    (?<mensaje>.*)
    $
  /x,
);

my %MES = (
  Jan => '01',
  Feb => '02',
  Mar => '03',
  Apr => '04',
  May => '05',
  Jun => '06',
  Jul => '07',
  Aug => '08',
  Sep => '09',
  Oct => '10',
  Nov => '11',
  Dec => '12',
);

# Niveles propios de cada herramienta -> palabra que entiende Normalizar.
my %NIVEL_POSTGRES = (
  LOG       => 'INFO',
  STATEMENT => 'INFO',
  DETAIL    => 'INFO',
  HINT      => 'INFO',
  CONTEXT   => 'INFO',
  QUERY     => 'INFO',
  NOTICE    => 'INFO',
  WARNING   => 'WARN',
  ERROR     => 'ERROR',
  FATAL     => 'FATAL',
  PANIC     => 'FATAL'
);
my %NIVEL_REDIS = ('.' => 'DEBUG', '-' => 'DEBUG', '*' => 'INFO', '#' => 'WARN');
my %NIVEL_MONGO = (F   => 'FATAL', E   => 'ERROR', W   => 'WARN', I   => 'INFO');

# Fecha a partir de partes sueltas -> 'AAAA-MM-DD HH:MM:SS[.f]' (UTC salvo que se indique zona).
sub _fecha ($cap, $hms) {
  my $mes = $cap->{mesn} // $MES{$cap->{mes} // ''} // return undef;
  return sprintf '%04d-%02d-%02dT%s', $cap->{anio}, $mes, $cap->{dia}, $hms;
}

# Nivel por código HTTP: 5xx error, 4xx advertencia, el resto informativo.
sub _nivel_http ($estado) {
  return $estado >= 500 ? 'ERROR' : $estado >= 400 ? 'WARN' : 'INFO';
}

# Ajustes por formato: llevan la hora a ISO-8601 y el nivel a una palabra conocida.
my %AJUSTE = (
  postgres => sub ($c) { $c->{ts} =~ s/ /T/; $c->{ts} .= 'Z'; $c->{nivel} = $NIVEL_POSTGRES{$c->{nivel}} // 'INFO' },
  rabbitmq => sub ($c) { $c->{ts} =~ s/ /T/ },
  mojo     => sub ($c) { $c->{ts} =~ s/ /T/; $c->{ts} .= 'Z' },
  redis    => sub ($c) { $c->{ts} = _fecha($c, $c->{hms}) . 'Z'; $c->{nivel} = $NIVEL_REDIS{$c->{simbolo}} },
  nginx    => sub ($c) {
    $c->{ts}    = _fecha($c, $c->{hms}) . $c->{zona};
    $c->{nivel} = _nivel_http($c->{estado});
  },
  nginx_error => sub ($c) { $c->{ts} = _fecha($c, $c->{hms}) . 'Z' },
  gin         => sub ($c) { $c->{ts} = _fecha($c, $c->{hms}) . 'Z'; $c->{nivel} = _nivel_http($c->{estado}) },
  nest        => sub ($c) {
    my $hora = $c->{hora12} % 12 + ($c->{ampm} eq 'PM' ? 12 : 0);
    $c->{ts}    = _fecha($c, sprintf('%02d:%s:%s', $hora, $c->{min}, $c->{seg})) . 'Z';
    $c->{nivel} = {LOG => 'INFO', VERBOSE => 'DEBUG'}->{$c->{nivel}} // $c->{nivel};
  },
);

# Orden de prueba: gana el primero que case.
my @ORDEN
  = qw(java acceso kv spring slog gunicorn python logfmt mojo postgres rabbitmq redis nginx nginx_error gin nest);

# Códigos de color ANSI (Nest, RabbitMQ): se quitan antes de parsear.
my $ANSI = qr/\e\[[0-9;]*[A-Za-z]/;

sub new ($class, %args) {
  my $self = $class->SUPER::new(%args);
  $self->id('parsear')     unless defined $self->id;
  $self->nombre('Parsear') unless defined $self->nombre;
  return $self;
}

sub procesar ($self, $registro) {
  my $linea = $registro->{linea} // '';
  $linea =~ s/$ANSI//g;

  # Líneas en blanco o solo espacios: se descartan silenciosamente.
  return undef if $linea =~ /^\s*$/;

  for my $formato (@ORDEN) {
    if (my %cap = _casar($FORMATOS{$formato}, $linea)) {
      $AJUSTE{$formato}->(\%cap) if $AJUSTE{$formato};
      $registro->{formato} = $formato;
      $registro->{crudo}   = $formato eq 'kv' || $formato eq 'slog' || $formato eq 'logfmt'
        ? {_pares_kv($linea), %cap}    # además parte los pares clave=valor
        : \%cap;
      return $registro;
    }
  }

  # JSON de una línea: slog de Go (ms07), Elasticsearch (db06) y MongoDB (db03).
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
  my $datos = eval { from_json($linea) };    # la línea ya llega decodificada (texto)
  return undef unless ref $datos eq 'HASH';
  my %crudo = map { $_ => $datos->{$_} } grep { defined $datos->{$_} && !ref $datos->{$_} } keys %$datos;

  # Elasticsearch (db06, ECS): @timestamp y log.level.
  $crudo{ts}    //= $crudo{'@timestamp'};
  $crudo{level} //= $crudo{'log.level'};

  # MongoDB (db03): {"t":{"$date":"..."},"s":"I","c":"NETWORK","msg":"..."}
  if (ref $datos->{t} eq 'HASH' && defined $datos->{t}{'$date'} && defined $crudo{s}) {
    $crudo{ts}    = $datos->{t}{'$date'};
    $crudo{level} = $NIVEL_MONGO{$crudo{s}} // ($crudo{s} =~ /^D/ ? 'DEBUG' : 'INFO');
  }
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
