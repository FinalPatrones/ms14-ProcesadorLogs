package ProcesadorLogs::Estado;
use Mojo::Base -base, -signatures;

use Fcntl      qw(:flock);
use Mojo::File qw(path);
use Mojo::JSON qw(decode_json encode_json);

# Estado de la tubería compartido entre procesos (S6-22).
#
# ms14 corre con el servidor prefork de Mojolicious (varios procesos). Guardar la
# última ejecución en una variable hacía que GET /estado respondiera 404 cuando caía
# en un proceso distinto del que ejecutó. Ahora vive en un archivo JSON, escrito con
# bloqueo y reemplazo atómico (escribir aparte y renombrar).
#
# Conserva las últimas $MAX_HISTORIAL ejecuciones y las últimas $MAX_ALARMAS alarmas.
# Se pierde al recrear el contenedor; la historia durable llega con db06 (S6-10b).

my $MAX_HISTORIAL = 30;
my $MAX_ALARMAS   = 100;

has archivo => sub { $ENV{MS14_ESTADO} // '/tmp/ms14-estado.json' };

sub leer ($self) {
  my $archivo = path($self->archivo);
  return {historial => [], alarmas => []} unless -s $archivo;
  my $datos = eval { decode_json($archivo->slurp) };
  return ref $datos eq 'HASH' ? $datos : {historial => [], alarmas => []};
}

# Agrega una ejecución (y sus alarmas) al principio. Devuelve el estado nuevo.
sub registrar ($self, $ejecucion) {
  my $archivo = path($self->archivo);
  $archivo->dirname->make_path;

  # El candado se mantiene abierto mientras se lee y reescribe el estado (a propósito).
  open my $candado, '>>', "$archivo.lock" or die    ## no critic (InputOutput::RequireBriefOpen)
    "No se pudo abrir el candado de $archivo: $!\n";
  flock $candado, LOCK_EX or die "No se pudo bloquear $archivo: $!\n";

  my $estado    = $self->leer;
  my @historial = ($ejecucion, @{$estado->{historial} // []});
  my @alarmas   = (@{$ejecucion->{alarmas} // []}, @{$estado->{alarmas} // []});
  splice @historial, $MAX_HISTORIAL if @historial > $MAX_HISTORIAL;
  splice @alarmas,   $MAX_ALARMAS   if @alarmas > $MAX_ALARMAS;
  my $nuevo = {historial => \@historial, alarmas => \@alarmas};

  my $temporal = path("$archivo.$$.tmp");
  $temporal->spew(encode_json($nuevo));
  rename "$temporal", "$archivo" or die "No se pudo guardar $archivo: $!\n";
  close $candado;
  return $nuevo;
}

1;
