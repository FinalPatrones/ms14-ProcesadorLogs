package ProcesadorLogs::Controller::Respaldos;
use Mojo::Base 'Mojolicious::Controller', -signatures;

use Mojo::File  qw(path);
use Mojo::JSON  qw(decode_json);
use Time::Local qw(timegm_modern);

# Estado del último respaldo (db16 → db21, Azure Blob) para la administración (UI-ADM-08).
# El script acciones-ud-respaldo de inf05 deja estado.json (0644) en la carpeta de logs
# (db15), que ms14 ya monta en solo lectura. Va bajo /admin/tuberia para usar la ruta
# /api/admin/tuberia que ya tiene inf01; la autorización es la de Tuberia#autorizar.
#
# GET /admin/tuberia/respaldos  {disponible, fecha, terminadoEn, resultado, etapa, azure,
#                                cifrado, tamano, detalle, horasDesde, atrasado}

# Si el último respaldo terminó hace más de esto, se marca atrasado (el timer es diario).
sub horas_atraso { return 26 }

sub archivo {
  return $ENV{RESPALDOS_ESTADO}
    // path($ENV{ACCIONES_UD_LOGS} // '/srv/acciones-ud/logs')->child('respaldos', 'estado.json')->to_string;
}

sub estado ($c) {
  my $ruta = path(archivo());
  unless (-f $ruta) {
    return $c->render(
      json => {disponible => \0, mensaje => 'Aún no hay un respaldo con estado: el timer nocturno lo escribe.'});
  }
  my $datos = eval { decode_json($ruta->slurp) };
  if (!$datos || ref $datos ne 'HASH') {
    return $c->render(json => {disponible => \0, mensaje => 'El archivo de estado del respaldo no es JSON válido.'});
  }
  my $horas = horas_desde($datos->{terminadoEn});
  return $c->render(
    json => {
      %$datos,
      disponible => \1,
      horasDesde => $horas,
      atrasado   => (!defined $horas || $horas > horas_atraso()) ? \1 : \0,
    }
  );
}

# Horas (con un decimal) desde una fecha ISO en UTC (AAAA-MM-DDTHH:MM:SSZ); undef si no se entiende.
sub horas_desde ($iso, $ahora = time) {
  return undef unless defined $iso && $iso =~ /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})Z$/;
  my $t = eval { timegm_modern($6, $5, $4, $3, $2 - 1, $1) };
  return undef unless defined $t;
  return sprintf('%.1f', ($ahora - $t) / 3600) + 0;
}

1;
