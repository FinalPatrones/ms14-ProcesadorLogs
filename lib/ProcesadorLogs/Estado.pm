package ProcesadorLogs::Estado;
use Mojo::Base -base, -signatures;

use Fcntl      qw(:flock);
use Mojo::File qw(path);
use Mojo::JSON qw(decode_json encode_json);

# Estado de la tubería compartido entre procesos (S6-22, S6-10b).
#
# ms14 corre con el servidor prefork de Mojolicious (varios procesos), así que el estado vive
# en un archivo JSON escrito con candado y reemplazo atómico (escribir aparte y renombrar):
#   historial  -> últimas $MAX_HISTORIAL ejecuciones
#   alarmas    -> últimas $MAX_ALARMAS alarmas, una por evento_id (la más reciente)
#   salida     -> outbox de AlarmaTecnica: `pendientes` (aún sin confirmar por RabbitMQ) y
#                 `publicadas` (eventId ya confirmados, para no volver a encolarlos)
#   programada -> hora de la última ejecución automática
#
# ms14 no tiene base de datos: el outbox va en este archivo. Una alarma se guarda aquí antes
# de publicarse y solo sale de `pendientes` con el basic.ack de RabbitMQ. En producción el
# archivo vive en un volumen (MS14_ESTADO) para sobrevivir a la recreación del contenedor.

my $MAX_HISTORIAL  = 30;
my $MAX_ALARMAS    = 100;
my $MAX_PUBLICADAS = 2000;

has archivo => sub { $ENV{MS14_ESTADO} // '/tmp/ms14-estado.json' };

sub _vacio { return {historial => [], alarmas => [], salida => {pendientes => [], publicadas => []}} }

sub leer ($self) {
  my $archivo = path($self->archivo);
  return _vacio() unless -s $archivo;
  my $datos = eval { decode_json($archivo->slurp) };
  return _vacio() unless ref $datos eq 'HASH';
  $datos->{$_}         //= [] for qw(historial alarmas);
  $datos->{salida}     //= {};
  $datos->{salida}{$_} //= [] for qw(pendientes publicadas);
  return $datos;
}

# Lee, cambia y guarda el estado con el candado tomado. $cambiar recibe el estado y lo
# modifica en su lugar; lo que devuelva se devuelve.
sub _con_candado ($self, $cambiar) {
  my $archivo = path($self->archivo);
  $archivo->dirname->make_path;

  # El candado se mantiene abierto mientras se lee y reescribe el estado (a propósito).
  open my $candado, '>>', "$archivo.lock" or die    ## no critic (InputOutput::RequireBriefOpen)
    "No se pudo abrir el candado de $archivo: $!\n";
  flock $candado, LOCK_EX or die "No se pudo bloquear $archivo: $!\n";

  my $estado    = $self->leer;
  my $resultado = $cambiar->($estado);

  my $temporal = path("$archivo.$$.tmp");
  $temporal->spew(encode_json($estado));
  rename "$temporal", "$archivo" or die "No se pudo guardar $archivo: $!\n";
  close $candado;
  return $resultado;
}

# Agrega una ejecución (y sus alarmas) al principio. Devuelve el estado nuevo.
sub registrar ($self, $ejecucion) {
  return $self->_con_candado(
    sub ($estado) {
      my @historial = ($ejecucion, @{$estado->{historial}});
      splice @historial, $MAX_HISTORIAL if @historial > $MAX_HISTORIAL;

      # Una alarma por evento_id: la del día en curso se vuelve a detectar en cada pasada.
      my (%vista, @alarmas);
      for my $a (@{$ejecucion->{alarmas} // []}, @{$estado->{alarmas}}) {
        my $clave = $a->{evento_id} // join '|', map { $_ // '' } @$a{qw(tipo servicio fecha detectada_en)};
        push @alarmas, $a unless $vista{$clave}++;
      }
      splice @alarmas, $MAX_ALARMAS if @alarmas > $MAX_ALARMAS;

      $estado->{historial}  = \@historial;
      $estado->{alarmas}    = \@alarmas;
      $estado->{programada} = $ejecucion->{finalizada_en} if ($ejecucion->{origen} // '') eq 'programada';
      return $estado;
    }
  );
}

# Encola eventos en la salida si no están pendientes ni publicados. Devuelve cuántos entraron.
sub encolar ($self, $eventos) {
  return $self->_con_candado(
    sub ($estado) {
      my $salida   = $estado->{salida};
      my %conocido = map  { $_ => 1 } @{$salida->{publicadas}}, map { $_->{eventId} } @{$salida->{pendientes}};
      my @nuevos   = grep { !$conocido{$_->{eventId}}++ } @$eventos;
      push @{$salida->{pendientes}}, @nuevos;
      return scalar @nuevos;
    }
  );
}

sub pendientes ($self) { return $self->leer->{salida}{pendientes} }

sub publicadas ($self) {
  return {map { $_ => 1 } @{$self->leer->{salida}{publicadas}}};
}

# Saca de pendientes los eventId confirmados por RabbitMQ y los anota como publicados.
sub confirmar ($self, $ids) {
  return $self->_con_candado(
    sub ($estado) {
      my %ok     = map { $_ => 1 } @$ids;
      my $salida = $estado->{salida};
      $salida->{pendientes} = [grep { !$ok{$_->{eventId}} } @{$salida->{pendientes}}];
      my @publicadas = (@$ids, @{$salida->{publicadas}});
      splice @publicadas, $MAX_PUBLICADAS if @publicadas > $MAX_PUBLICADAS;
      $salida->{publicadas} = \@publicadas;
      return scalar @{$salida->{pendientes}};
    }
  );
}

1;
