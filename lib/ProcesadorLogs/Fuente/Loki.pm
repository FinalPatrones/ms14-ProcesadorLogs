package ProcesadorLogs::Fuente::Loki;
use Mojo::Base -base, -signatures;

use Mojo::URL;
use Mojo::UserAgent;
use Time::Local qw(timegm);

# Fuente de la tubería: db07 Loki, por su API HTTP (query_range), con la etiqueta
# `servicio` que pone inf03 Alloy. Se elige con MS14_FUENTE=loki y MS14_LOKI_URL.
#
# En la VPS el stack de observabilidad está apagado desde el 12-nov (falta de RAM) y la
# fuente por defecto es db15 (ProcesadorLogs::Fuente::Db15). Esta fuente queda lista para
# cuando se vuelva a encender con OBSERVABILIDAD_ACTIVA=true: los filtros no cambian,
# solo la entrada (patrón tubería y filtro).

has url    => sub { $ENV{MS14_LOKI_URL} // 'http://db07:3100' };
has limite => 5000;
has ua     => sub { Mojo::UserAgent->new(connect_timeout => 5, request_timeout => 60) };

sub nombre ($self) { 'db07' }

# Día UTC en nanosegundos [inicio, fin).
sub _rango ($fecha) {
  my ($a, $m, $d) = split /-/, $fecha;
  my $inicio = timegm(0, 0, 0, $d, $m - 1, $a);
  return ($inicio . '000000000', ($inicio + 86_400) . '000000000');
}

sub _get ($self, $ruta, %consulta) {
  my $url = Mojo::URL->new($self->url)->path($ruta)->query(%consulta);
  my $res = $self->ua->get($url)->result;
  die 'Loki respondió ' . $res->code . " en $ruta\n" unless $res->is_success;
  return $res->json->{data};
}

sub servicios ($self, $fecha) {
  my ($inicio, $fin) = _rango($fecha);
  my $valores = $self->_get('/loki/api/v1/label/servicio/values', start => $inicio, end => $fin) // [];
  return [sort @$valores];
}

# Iterador que pide las líneas por páginas, de la más vieja a la más nueva.
sub lineas ($self, $servicio, $fecha) {
  my ($desde, $fin) = _rango($fecha);
  my @pendientes;
  my $agotado = 0;
  return sub {
    while (!@pendientes && !$agotado) {
      my $datos = $self->_get(
        '/loki/api/v1/query_range',
        query     => qq({servicio="$servicio"}),
        start     => $desde,
        end       => $fin,
        limit     => $self->limite,
        direction => 'forward',
      );
      my @valores = sort { $a->[0] <=> $b->[0] } map { @{$_->{values} // []} } @{$datos->{result} // []};
      $agotado = @valores < $self->limite;
      if (@valores) {
        push @pendientes, map { $_->[1] } @valores;
        $desde = $valores[-1][0] + 1;
      }
    }
    return shift @pendientes;
  };
}

sub archivo ($self, $servicio, $fecha) { "loki:$servicio-$fecha" }

1;
