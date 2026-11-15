package ProcesadorLogs::Alarmas;
use Mojo::Base -base, -signatures;

use Digest::SHA qw(sha1_hex);
use POSIX       qw(strftime);

# Detección de alarmas técnicas sobre el resultado de un día de la tubería (S6-22, S6-10b).
#
# Mira el resumen por servicio que deja la tubería y marca:
#   RAFAGA_ERRORES    -> al menos umbral_rafaga líneas ERROR/FATAL de un servicio dentro de
#                        ventana_rafaga segundos (CRITICA si hay un FATAL en la ventana)
#   ERRORES_ALTOS     -> líneas ERROR o FATAL de un servicio en el día >= umbral_errores
#   LINEAS_ILEGIBLES  -> porcentaje de líneas descartadas de un servicio >= umbral_descartadas
#                        (solo si el servicio tiene al menos minimo_lineas)
#
# Cada alarma lleva un evento_id determinista (tipo, servicio, día y comienzo de la ráfaga):
# la tubería reprocesa el día en curso varias veces y la misma alarma no se avisa dos veces.
# RAFAGA_ERRORES y ERRORES_ALTOS se publican como AlarmaTecnica (E30) hacia ms08;
# LINEAS_ILEGIBLES solo se muestra en el panel (es un problema de formato, no de operación).

has umbral_errores     => sub { _entero($ENV{MS14_UMBRAL_ERRORES},     10) };
has umbral_descartadas => sub { _entero($ENV{MS14_UMBRAL_DESCARTADAS}, 50) };
has minimo_lineas      => sub { _entero($ENV{MS14_MINIMO_LINEAS},      20) };
has umbral_rafaga      => sub { _entero($ENV{MS14_RAFAGA_ERRORES},     10) };
has ventana_rafaga     => sub { _entero($ENV{MS14_RAFAGA_SEGUNDOS},    300) };

my %PUBLICABLE = (RAFAGA_ERRORES => 1, ERRORES_ALTOS => 1);

sub _entero ($valor, $defecto) {
  return defined $valor && $valor =~ /^\d+$/ && $valor > 0 ? $valor + 0 : $defecto;
}

sub umbrales ($self) {
  return {
    errores        => $self->umbral_errores,
    descartadas    => $self->umbral_descartadas,
    minimo_lineas  => $self->minimo_lineas,
    rafaga         => $self->umbral_rafaga,
    ventana_rafaga => $self->ventana_rafaga,
  };
}

# $resultado: lo que devuelve Pipeline->procesar_dia. Devuelve un array-ref de alarmas,
# de la más grave a la menos grave.
sub detectar ($self, $resultado, $detectada_en) {
  my @alarmas;
  my $servicios = $resultado->{servicios} // {};
  my $fecha     = $resultado->{fecha};
  for my $servicio (sort keys %$servicios) {
    my $s       = $servicios->{$servicio};
    my $niveles = $s->{niveles} // {};

    push @alarmas, $self->_rafagas($servicio, $fecha, $s->{errores_en} // []);

    my $errores = ($niveles->{ERROR} // 0) + ($niveles->{FATAL} // 0);
    if ($errores >= $self->umbral_errores) {
      push @alarmas,
        {
        tipo      => 'ERRORES_ALTOS',
        severidad => ($niveles->{FATAL} ? 'CRITICA' : 'ALTA'),
        servicio  => $servicio,
        fecha     => $fecha,
        valor     => $errores,
        umbral    => $self->umbral_errores,
        mensaje   => "$servicio registró $errores líneas ERROR/FATAL el $fecha (umbral " . $self->umbral_errores . ').',
        };
    }
    my $lineas = $s->{lineas} // 0;
    next if $lineas < $self->minimo_lineas;
    my $porcentaje = int(100 * ($s->{descartadas} // 0) / $lineas);
    if ($porcentaje >= $self->umbral_descartadas) {
      push @alarmas,
        {
        tipo      => 'LINEAS_ILEGIBLES',
        severidad => 'MEDIA',
        servicio  => $servicio,
        fecha     => $fecha,
        valor     => $porcentaje,
        umbral    => $self->umbral_descartadas,
        mensaje   => "El $porcentaje % de las líneas de $servicio no se pudo leer el $fecha (¿formato de log nuevo?).",
        };
    }
  }
  for my $a (@alarmas) {
    $a->{detectada_en} = $detectada_en;
    $a->{publicable}   = $PUBLICABLE{$a->{tipo}} ? \1 : \0;
    $a->{evento_id}    = evento_id($a);
  }
  my %peso = (CRITICA => 0, ALTA => 1, MEDIA => 2);
  return [sort { $peso{$a->{severidad}} <=> $peso{$b->{severidad}} || $a->{servicio} cmp $b->{servicio} } @alarmas];
}

# Ráfagas: recorre las horas de los errores en orden y, desde cada una, cuenta cuántas caen
# en la ventana. Al encontrar una ráfaga salta al final de su ventana (no se solapan).
sub _rafagas ($self, $servicio, $fecha, $errores_en) {
  my @errores = sort { $a->[0] <=> $b->[0] } grep { $_->[0] } @$errores_en;
  my ($n, $ventana) = ($self->umbral_rafaga, $self->ventana_rafaga);
  my @rafagas;
  my $i = 0;
  while ($i + $n - 1 < @errores) {
    my $j = $i;
    $j++ while $j + 1 < @errores && $errores[$j + 1][0] < $errores[$i][0] + $ventana;
    my $cuantos = $j - $i + 1;
    if ($cuantos < $n) {
      $i++;
      next;
    }
    my $fatal = grep { $_->[1] eq 'FATAL' } @errores[$i .. $j];
    my ($desde, $hasta) = map { strftime('%Y-%m-%dT%H:%M:%SZ', gmtime $_->[0]) } @errores[$i, $j];
    push @rafagas,
      {
      tipo             => 'RAFAGA_ERRORES',
      severidad        => ($fatal ? 'CRITICA' : 'ALTA'),
      servicio         => $servicio,
      fecha            => $fecha,
      valor            => $cuantos,
      umbral           => $n,
      ventana_segundos => $ventana,
      desde            => $desde,
      hasta            => $hasta,
      mensaje          => "$servicio registró $cuantos errores entre las "
        . substr($desde, 11, 8)
        . ' y las '
        . substr($hasta, 11, 8)
        . " UTC del $fecha (umbral: $n en $ventana s).",
      };
    $i = $j + 1;
  }
  return @rafagas;
}

# UUID (con forma de versión 5) derivado de lo que identifica a la alarma.
sub evento_id ($alarma) {
  my $h = sha1_hex(join '|', 'ms14', @$alarma{qw(tipo servicio fecha)}, $alarma->{desde} // '');
  substr $h, 12, 1, '5';
  substr $h, 16, 1, (qw(8 9 a b))[hex(substr $h, 16, 1) % 4];
  return join '-', substr($h, 0, 8), substr($h, 8, 4), substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12);
}

# Evento AlarmaTecnica (E30) con el sobre plano del contrato de eventos.
sub a_evento ($alarma) {
  return {
    eventId    => $alarma->{evento_id},
    tipo       => 'AlarmaTecnica',
    version    => 1,
    productor  => 'ms14',
    ocurridoEn => $alarma->{hasta} // $alarma->{detectada_en},
    componente => $alarma->{servicio},
    nivel      => $alarma->{severidad} eq 'CRITICA' ? 'CRITICA' : 'ADVERTENCIA',
    regla      => $alarma->{tipo},
    mensaje    => $alarma->{mensaje},
    (
      $alarma->{tipo} eq 'RAFAGA_ERRORES'
      ? (ocurrencias => $alarma->{valor} + 0, ventanaSegundos => $alarma->{ventana_segundos} + 0)
      : ()
    ),
  };
}

1;
