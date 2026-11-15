package ProcesadorLogs::Controller::Tuberia;
use Mojo::Base 'Mojolicious::Controller', -signatures;

use Mojo::IOLoop;
use ProcesadorLogs::Alarmas;
use ProcesadorLogs::Ejecucion;
use ProcesadorLogs::Estado;
use ProcesadorLogs::Programador;

# Administración de la tubería (ms14, S5-14 y S6-22). inf01 publica /api/admin/tuberia/*
# con JWT y entrega X-Usuario-Id y X-Usuario-Roles; solo entra el administrador.
#
# POST /admin/tuberia/ejecutar?fecha=AAAA-MM-DD  procesa (o reprocesa) un día: indexa en db06
#                                                y publica las AlarmaTecnica (S6-10b).
# GET  /admin/tuberia/estado                     última ejecución, detalle por servicio,
#                                                historial, alarmas y salida de eventos.
#
# Además, el programador (ProcesadorLogs::Programador) ejecuta el día en curso cada
# MS14_CADA_SEGUNDOS sin que nadie lo pida.

sub _estado_archivo { ProcesadorLogs::Estado->new }

# under: exige sesión y rol ADMINISTRADOR.
sub autorizar ($c) {
  unless (length($c->req->headers->header('X-Usuario-Id') // '')) {
    $c->render(status => 401, json => {codigo => 'no_autenticado', mensaje => 'Falta la sesión.'});
    return undef;
  }
  my %roles = map { s/^\s+|\s+$//gr => 1 } split /,/, $c->req->headers->header('X-Usuario-Roles') // '';
  unless ($roles{ADMINISTRADOR}) {
    $c->render(
      status => 403,
      json   => {
        codigo  => 'sin_permiso',
        mensaje => 'Solo el administrador gestiona la tubería de logs.'
      }
    );
    return undef;
  }
  return 1;
}

# POST /admin/tuberia/ejecutar?fecha=AAAA-MM-DD
#
# La ejecución corre en un subproceso (Mojo::IOLoop->subprocess): un día de db03 tarda varios
# segundos entre filtros e indexación y no debe bloquear al worker del prefork, que el
# servidor reinicia si deja de latir. MS14_SUBPROCESO=0 la corre en el mismo proceso (pruebas).
sub ejecutar ($c) {
  my $fecha = $c->param('fecha') // '';
  if (!_fecha_valida($fecha)) {
    return $c->render(
      status => 400,
      json   => {
        codigo  => 'fecha_invalida',
        mensaje => 'Falta el parámetro fecha o no tiene formato AAAA-MM-DD.',
      }
    );
  }
  my $quien   = $c->req->headers->header('X-Usuario-Id');
  my $trabajo = sub { ProcesadorLogs::Ejecucion->new->ejecutar($fecha, origen => 'manual', solicitada_por => $quien) };
  my $listo   = sub ($e) {
    return $c->render(status => 500, json => {codigo => 'error_tuberia', mensaje => $e->{mensaje_error}})
      if $e->{estado} eq 'fallida';
    return $c->render(
      status => 202,
      json   => {
        ejecucion_id => $e->{ejecucion_id},
        fecha        => $fecha,
        estado       => $e->{estado},
        alarmas      => scalar @{$e->{alarmas}},
        indexados    => $e->{indexacion}{nuevos},
        publicadas   => $e->{publicacion}{publicadas},
      }
    );
  };

  return $listo->($trabajo->()) if ($ENV{MS14_SUBPROCESO} // '1') eq '0';
  $c->inactivity_timeout(600)->render_later;
  Mojo::IOLoop->subprocess->run_p($trabajo)->then($listo)->catch(
    sub ($error) {
      $c->render(status => 500, json => {codigo => 'error_tuberia', mensaje => "$error"});
    }
  );
  return;
}

sub _fecha_valida ($fecha) {
  my ($mes, $dia) = $fecha =~ /^\d{4}-(\d{2})-(\d{2})$/ or return 0;
  return $mes >= 1 && $mes <= 12 && $dia >= 1 && $dia <= 31;
}

# GET /admin/tuberia/estado
sub estado ($c) {
  my $estado = _estado_archivo()->leer;
  my ($ultima, @anteriores) = @{$estado->{historial} // []};
  return $c->render(
    status => 404,
    json   => {
      codigo  => 'sin_ejecucion',
      mensaje => 'Todavía no se ha ejecutado la tubería.',
    }
  ) unless $ultima;
  return $c->render(
    json => {
      %$ultima,
      historial         => [map { _resumen($_) } $ultima, @anteriores],
      alarmas_recientes => $estado->{alarmas} // [],
      umbrales          => ProcesadorLogs::Alarmas->new->umbrales,
      salida            => {
        pendientes => scalar @{$estado->{salida}{pendientes}},
        publicadas => scalar @{$estado->{salida}{publicadas}},
      },
      programacion => {
        cada_segundos     => ProcesadorLogs::Programador->new->cada,
        ultima_programada => $estado->{programada},
      },
    }
  );
}

my @CAMPOS_RESUMEN = qw(ejecucion_id fecha estado origen iniciada_en finalizada_en lineas_procesadas
  documentos_indexados errores continuaciones solicitada_por);

sub _resumen ($e) {
  my %resumen = map { $_ => $e->{$_} } grep { exists $e->{$_} } @CAMPOS_RESUMEN;
  $resumen{alarmas}   = scalar @{$e->{alarmas} // []};
  $resumen{indexados} = $e->{indexacion}{nuevos} if ref $e->{indexacion} eq 'HASH';
  return \%resumen;
}

1;
