package ProcesadorLogs::Controller::Tuberia;
use Mojo::Base 'Mojolicious::Controller', -signatures;

use ProcesadorLogs::Alarmas;
use ProcesadorLogs::Estado;
use ProcesadorLogs::Pipeline;

# Administración de la tubería (ms14, S5-14 y S6-22). inf01 publica /api/admin/tuberia/*
# con JWT y entrega X-Usuario-Id y X-Usuario-Roles; solo entra el administrador.
#
# POST /admin/tuberia/ejecutar?fecha=AAAA-MM-DD  procesa (o reprocesa) un día de db15.
# GET  /admin/tuberia/estado                     última ejecución, detalle por servicio,
#                                                historial y alarmas técnicas recientes.
#
# La tubería aún no escribe en db06 ni publica AlarmaTecnica: eso es S6-10b (AUD-207).
# Las alarmas se detectan con umbrales (ProcesadorLogs::Alarmas) para el panel.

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

  my $inicio    = _ahora_iso();
  my $res       = eval { ProcesadorLogs::Pipeline->new->procesar_dia($fecha) };
  my $error     = $@;
  my $alarmas   = ProcesadorLogs::Alarmas->new;
  my $ejecucion = {
    ejecucion_id   => 'ejec_' . ($fecha =~ s/-//gr) . '_' . ($inicio =~ s/\D//gr),
    fecha          => $fecha,
    iniciada_en    => $inicio,
    finalizada_en  => _ahora_iso(),
    solicitada_por => $c->req->headers->header('X-Usuario-Id'),
  };

  if ($error) {
    $ejecucion = {
      %$ejecucion,
      estado               => 'fallida',
      lineas_procesadas    => 0,
      documentos_indexados => 0,
      errores              => 1,
      mensaje_error        => "$error",
      servicios            => {},
      niveles              => {},
      alarmas              => []
    };
    _estado_archivo()->registrar($ejecucion);
    return $c->render(status => 500, json => {codigo => 'error_tuberia', mensaje => "$error"});
  }

  $ejecucion = {
    %$ejecucion,
    estado               => 'completada',
    lineas_procesadas    => $res->{lineas},
    documentos_indexados => $res->{ok},
    errores              => $res->{descartadas},
    continuaciones       => $res->{continuaciones},
    servicios            => $res->{servicios},
    niveles              => $res->{niveles},
    alarmas              => $alarmas->detectar($res, $ejecucion->{finalizada_en}),
  };
  _estado_archivo()->registrar($ejecucion);

  return $c->render(
    status => 202,
    json   => {
      ejecucion_id => $ejecucion->{ejecucion_id},
      fecha        => $fecha,
      estado       => 'completada',
      alarmas      => scalar @{$ejecucion->{alarmas}},
    }
  );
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
    }
  );
}

my @CAMPOS_RESUMEN = qw(ejecucion_id fecha estado iniciada_en finalizada_en lineas_procesadas
  documentos_indexados errores continuaciones solicitada_por);

sub _resumen ($e) {
  my %resumen = map { $_ => $e->{$_} } grep { exists $e->{$_} } @CAMPOS_RESUMEN;
  $resumen{alarmas} = scalar @{$e->{alarmas} // []};
  return \%resumen;
}

sub _ahora_iso {
  my @t = gmtime;
  return sprintf '%04d-%02d-%02dT%02d:%02d:%02dZ', $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0];
}

1;
