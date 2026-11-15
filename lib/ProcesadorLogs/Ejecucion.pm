package ProcesadorLogs::Ejecucion;
use Mojo::Base -base, -signatures;

use POSIX qw(strftime);
use ProcesadorLogs::Alarmas;
use ProcesadorLogs::Estado;
use ProcesadorLogs::Indexador;
use ProcesadorLogs::Pipeline;
use ProcesadorLogs::Publicador;

# Una ejecución completa de la tubería sobre un día (S6-10b):
#
#   1. fuente (db15 o db07) -> filtros -> db06 (logs-AAAA.MM.DD), por lotes y sin duplicar;
#   2. alarmas técnicas con umbrales (ProcesadorLogs::Alarmas);
#   3. las publicables entran a la salida del estado (outbox) y se publican como
#      AlarmaTecnica en inf02 /soporte con publisher confirms; ms08 las avisa al equipo;
#   4. la ejecución queda en el historial del panel (/admin/tuberia/estado).
#
# La usan POST /admin/tuberia/ejecutar (origen manual) y el programador (origen programada).
# Un fallo de db06 o de inf02 no tumba la ejecución: queda anotado y se reintenta en la
# siguiente (la indexación no duplica y la salida conserva lo pendiente).

has pipeline   => sub { ProcesadorLogs::Pipeline->new };
has indexador  => sub { ProcesadorLogs::Indexador->new };
has publicador => sub { ProcesadorLogs::Publicador->new };
has alarmas    => sub { ProcesadorLogs::Alarmas->new };
has estado     => sub { ProcesadorLogs::Estado->new };

sub ahora_iso { return strftime('%Y-%m-%dT%H:%M:%SZ', gmtime) }

# Devuelve la ejecución registrada (sin los documentos).
sub ejecutar ($self, $fecha, %op) {
  my $inicio    = ahora_iso();
  my $ejecucion = {
    ejecucion_id   => 'ejec_' . ($fecha =~ s/-//gr) . '_' . ($inicio =~ s/\D//gr),
    fecha          => $fecha,
    origen         => $op{origen} // 'manual',
    iniciada_en    => $inicio,
    solicitada_por => $op{solicitada_por},
  };

  my $indexador = $self->indexador;
  my $error_indexacion;
  my $sumidero = sub ($docs) {
    return if defined $error_indexacion || !$indexador->activo;
    eval { $indexador->indexar($docs); 1 } or $error_indexacion = "$@" =~ s/\s+\z//r;
  };

  my $res = eval { $self->pipeline->procesar_dia($fecha, $sumidero) };
  if (my $error = $@) {
    return $self->estado->registrar(
      {
        %$ejecucion,
        estado               => 'fallida',
        finalizada_en        => ahora_iso(),
        lineas_procesadas    => 0,
        documentos_indexados => 0,
        errores              => 1,
        mensaje_error        => "$error" =~ s/\s+\z//r,
        servicios            => {},
        niveles              => {},
        alarmas              => [],
      }
    )->{historial}[0];
  }

  my $fin     = ahora_iso();
  my $alarmas = $self->alarmas->detectar($res, $fin);
  my $publicacion
    = $self->_publicar([map { ProcesadorLogs::Alarmas::a_evento($_) } grep { ${$_->{publicable}} } @$alarmas]);
  my $publicadas = $self->estado->publicadas;
  $_->{publicada} = $publicadas->{$_->{evento_id}} ? \1 : \0 for @$alarmas;

  # Las horas de los errores solo sirven para detectar ráfagas: no van al estado.
  delete $_->{errores_en} for values %{$res->{servicios}};

  my $indexacion = $indexador->resumen;
  $indexacion->{error} = $error_indexacion if defined $error_indexacion;

  return $self->estado->registrar(
    {
      %$ejecucion,
      estado               => 'completada',
      finalizada_en        => $fin,
      fuente               => $res->{fuente},
      lineas_procesadas    => $res->{lineas},
      documentos_indexados => $res->{ok},
      errores              => $res->{descartadas},
      continuaciones       => $res->{continuaciones},
      servicios            => $res->{servicios},
      niveles              => $res->{niveles},
      indexacion           => $indexacion,
      publicacion          => $publicacion,
      alarmas              => $alarmas,
    }
  )->{historial}[0];
}

# Encola en la salida y publica todo lo pendiente (también lo que quedó de antes).
sub _publicar ($self, $eventos) {
  my $estado     = $self->estado;
  my $publicador = $self->publicador;
  my $encoladas  = $estado->encolar($eventos);
  my %r          = (activa => $publicador->activo ? \1 : \0, encoladas => $encoladas, publicadas => 0);
  my $pendientes = $estado->pendientes;
  if ($publicador->activo && @$pendientes) {
    my $ids = eval { $publicador->publicar($pendientes) } // [];
    $r{error} = "$@" =~ s/\s+\z//r if $@;
    $estado->confirmar($ids) if @$ids;
    $r{publicadas} = scalar @$ids;
    $publicador->cerrar;
  }
  $r{pendientes} = scalar @{$estado->pendientes};
  return \%r;
}

1;
