package ProcesadorLogs::Pipeline::Normalizar;
use Mojo::Base 'ProcesadorLogs::Pipeline::Filtro', -signatures;

use Digest::SHA qw(sha1_hex);

# Filtro 2 de la tubería: NORMALIZAR.
#
# Toma el registro crudo que produjo Parsear (campos con nombres distintos según
# el formato de cada servicio) y lo lleva al ESQUEMA COMÚN del catálogo (ms14):
#
#   hora      -> marca de tiempo ISO-8601 en UTC
#   servicio  -> ms01..ms14
#   nivel     -> TRACE | DEBUG | INFO | WARN | ERROR | FATAL
#   usuario   -> id de usuario, o undef si no aplica
#   traceId   -> id de traza distribuida, o undef
#   evento    -> nombre del evento / acción
#   mensaje   -> texto del log (S6-10b: lo usan Clasificar y el índice logs-* de db06)
#
# Además calcula un IDENTIFICADOR DETERMINISTA por línea (hash de servicio +
# archivo + número de línea). Reprocesar un día produce el mismo id, así que la
# indexación en db06 es idempotente (no duplica documentos).
#
# Mapeo de nombres de campo heterogéneos -> campo canónico del esquema común.
my %ALIAS = (
  hora     => [qw(ts timestamp time fecha hora)],
  servicio => [qw(servicio svc service ms)],
  nivel    => [qw(nivel level lvl severity)],
  usuario  => [qw(usuario user usr uid user_id)],
  traceId  => [qw(trace traceId traceid trace_id tid)],
  evento   => [qw(evento event evt accion action)],
  mensaje  => [qw(mensaje msg message)],
);

# Equivalencias de nivel -> forma canónica en mayúsculas.
my %NIVEL = (
  trace     => 'TRACE',
  debug     => 'DEBUG',
  info      => 'INFO',
  inf       => 'INFO',
  warn      => 'WARN',
  warning   => 'WARN',
  err       => 'ERROR',
  error     => 'ERROR',
  fatal     => 'FATAL',
  crit      => 'FATAL',
  critical  => 'FATAL',
  notice    => 'INFO',
  log       => 'INFO',
  verbose   => 'DEBUG',
  alert     => 'FATAL',
  emergency => 'FATAL',
  panic     => 'FATAL',
);

sub new ($class, %args) {
  my $self = $class->SUPER::new(%args);
  $self->id('normalizar')     unless defined $self->id;
  $self->nombre('Normalizar') unless defined $self->nombre;
  return $self;
}

sub procesar ($self, $registro) {
  my $crudo = $registro->{crudo};

  # Sin campos crudos no se puede normalizar (Parsear debió ejecutarse antes).
  return undef unless ref $crudo eq 'HASH';

  my %doc;
  for my $campo (keys %ALIAS) {
    $doc{$campo} = _primero($crudo, @{$ALIAS{$campo}});
  }

  # servicio: si la línea no lo trae, se usa el del nombre de archivo (db15).
  $doc{servicio} //= $registro->{servicio};

  # hora: a ISO-8601 UTC. Si no hay marca válida, el registro se descarta:
  # sin hora un log técnico no sirve para ordenar ni medir latencias.
  $doc{hora} = _a_iso_utc($doc{hora});
  return undef unless defined $doc{hora};

  # nivel canónico; por defecto INFO.
  $doc{nivel} = _nivel_canonico($doc{nivel});

  # Limpia vacíos: deja undef en vez de cadena vacía.
  for my $k (qw(usuario traceId evento mensaje)) {
    $doc{$k} = undef if defined $doc{$k} && !length $doc{$k};
  }

  # Identificador determinista por línea -> idempotencia al reprocesar.
  $doc{id} = _id_determinista($registro);

  $doc{formato} = $registro->{formato};

  $registro->{doc} = \%doc;
  return $registro;
}

# Devuelve el primer valor presente (con longitud) entre varias claves alias.
sub _primero ($h, @claves) {
  for my $k (@claves) {
    return $h->{$k} if defined $h->{$k} && length $h->{$k};
  }
  return undef;
}

sub _nivel_canonico ($nivel) {
  return 'INFO' unless defined $nivel && length $nivel;
  return $NIVEL{lc $nivel} // uc $nivel;
}

# Normaliza la marca de tiempo a ISO-8601 UTC con sufijo Z.
#   2026-11-04 09:15:30      -> 2026-11-04T09:15:30Z
#   2026-11-04T09:15:30.123Z -> 2026-11-04T09:15:30.123Z  (se respeta)
# Devuelve undef si no reconoce una fecha-hora.
sub _a_iso_utc ($ts) {
  return undef unless defined $ts && length $ts;
  return undef unless $ts =~ /
    ^\s*
    (?<fecha>\d{4}-\d{2}-\d{2})
    [T ]
    (?<hora>\d{2}:\d{2}:\d{2}(?:\.\d+)?)
    (?<zona>Z|[+-]\d{2}:?\d{2})?
    \s*$
  /x;
  my ($fecha, $hora, $zona) = ($+{fecha}, $+{hora}, $+{zona});

  # Sin zona explícita se asume UTC (acuerdo de formato de db15).
  $zona = 'Z' if !defined $zona || $zona eq 'Z' || $zona eq '+00:00' || $zona eq '+0000';
  return "${fecha}T${hora}${zona}";
}

# id = sha1(servicio | archivo | nro de línea). Estable entre reprocesos.
sub _id_determinista ($registro) {
  my $servicio = $registro->{servicio}  // 'desconocido';
  my $archivo  = $registro->{archivo}   // 'desconocido';
  my $nro      = $registro->{linea_nro} // 0;
  return sha1_hex(join '|', $servicio, $archivo, $nro);
}

1;
