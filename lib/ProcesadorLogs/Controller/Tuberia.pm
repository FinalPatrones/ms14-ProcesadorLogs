package ProcesadorLogs::Controller::Tuberia;
use Mojo::Base 'Mojolicious::Controller', -signatures;

use ProcesadorLogs::Pipeline;

# Controlador de administración de la tubería (ms14).
#
# En esta etapa (S5-14) la tubería trae los dos primeros filtros (parsear y
# normalizar) y aún NO escribe en db06 ni publica AlarmaTecnica; eso llega con
# S6-10. Por eso 'ejecutar' corre la tubería en el día pedido y devuelve el
# conteo de líneas procesadas/descartadas, que es lo que necesita 'estado'.

# Guarda en memoria el resultado de la última ejecución (placeholder hasta que
# haya persistencia). Suficiente para GET /admin/tuberia/estado.
my $ULTIMA;

# POST /admin/tuberia/ejecutar?fecha=AAAA-MM-DD
sub ejecutar ($c) {
  my $fecha = $c->param('fecha') // '';
  unless ($fecha =~ /^\d{4}-\d{2}-\d{2}$/) {
    return $c->render(status => 400, json => {
      codigo  => 'fecha_invalida',
      mensaje => 'Falta el parámetro fecha o no tiene formato AAAA-MM-DD.',
    });
  }

  my $inicio = _ahora_iso();
  my $res = eval { ProcesadorLogs::Pipeline->new->procesar_dia($fecha) };
  if (my $err = $@) {
    $ULTIMA = {
      fecha => $fecha, estado => 'fallida',
      iniciada_en => $inicio, finalizada_en => _ahora_iso(),
      lineas_procesadas => 0, documentos_indexados => 0, errores => 1,
    };
    return $c->render(status => 500, json => {
      codigo => 'error_tuberia', mensaje => "$err",
    });
  }

  $ULTIMA = {
    ejecucion_id         => 'ejec_' . ($fecha =~ s/-//gr),
    fecha                => $fecha,
    estado               => 'completada',
    iniciada_en          => $inicio,
    finalizada_en        => _ahora_iso(),
    lineas_procesadas    => $res->{lineas},
    documentos_indexados => $res->{ok},
    errores              => $res->{descartadas},
  };

  return $c->render(status => 202, json => {
    ejecucion_id => $ULTIMA->{ejecucion_id},
    fecha        => $fecha,
    estado       => 'completada',
  });
}

# GET /admin/tuberia/estado
sub estado ($c) {
  return $c->render(status => 404, json => {
    codigo => 'sin_ejecucion', mensaje => 'Todavía no se ha ejecutado la tubería.',
  }) unless $ULTIMA;
  return $c->render(json => $ULTIMA);
}

sub _ahora_iso {
  my @t = gmtime;
  return sprintf '%04d-%02d-%02dT%02d:%02d:%02dZ',
    $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0];
}

1;
