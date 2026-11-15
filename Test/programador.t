use Mojo::Base -strict, -signatures;
use Test::More;

use Fcntl      qw(:flock);
use File::Temp qw(tempdir);
use Mojo::IOLoop;
use ProcesadorLogs::Estado;
use ProcesadorLogs::Programador;

my $dir    = tempdir(CLEANUP => 1);
my $estado = ProcesadorLogs::Estado->new(archivo => "$dir/estado.json");
my $ahora  = 1794617115;                                                   # 2026-11-14T00:45:15Z
my @ejecutadas;
my $prog = ProcesadorLogs::Programador->new(
  cada     => 900,
  estado   => $estado,
  candado  => "$dir/programador.lock",
  reloj    => sub { $ahora },
  ejecutor => sub ($fecha) {
    push @ejecutadas, $fecha;
    $estado->registrar({origen => 'programada', fecha => $fecha, finalizada_en => '2026-11-14T00:45:15Z'});
  },
);

# Intervalo por defecto: 900 s en producción, apagado fuera de ella; MS14_CADA_SEGUNDOS manda.
{
  local $ENV{MS14_CADA_SEGUNDOS};
  local $ENV{MOJO_MODE} = 'production';
  is(ProcesadorLogs::Programador->new->cada, 900, 'producción: cada 15 min');
  $ENV{MOJO_MODE} = 'development';
  is(ProcesadorLogs::Programador->new->cada, 0, 'desarrollo: apagado');
  $ENV{MS14_CADA_SEGUNDOS} = '120';
  is(ProcesadorLogs::Programador->new->cada, 120, 'configurable');
  $ENV{MS14_CADA_SEGUNDOS} = '0';
  ok !ProcesadorLogs::Programador->new->iniciar, 'con 0 no se registra el temporizador';
}

# Antes de la 01:00 UTC procesa también el día anterior.
is_deeply [$prog->fechas], ['2026-11-13', '2026-11-14'], 'ayer y hoy en la primera hora';
{
  local $prog->{reloj} = sub { $ahora + 3600 };
  is_deeply [$prog->fechas], ['2026-11-14'], 'después solo hoy';
}

ok $prog->toca,       'sin ejecución previa toca';
ok $prog->revisar(1), 'ejecuta';
is_deeply \@ejecutadas, ['2026-11-13', '2026-11-14'], 'los dos días';
ok !$prog->toca,       'recién ejecutada no toca';
ok !$prog->revisar(1), 'no vuelve a ejecutar antes del intervalo';
$ahora += 900;
ok $prog->toca, 'pasado el intervalo toca';

# Otro worker con el candado tomado: este no ejecuta.
open my $otro, '>>', "$dir/programador.lock" or die $!;
flock $otro, LOCK_EX or die $!;
ok !$prog->revisar(1), 'con el candado tomado por otro proceso no ejecuta';
close $otro;

# En el servidor, la ejecución va en un subproceso.
@ejecutadas = ();
ok $prog->revisar, 'arranca en un subproceso';
my $n_antes = scalar @{$estado->leer->{historial}};
my $vigia = Mojo::IOLoop->recurring(0.1 => sub { Mojo::IOLoop->stop if @{$estado->leer->{historial}} >= $n_antes + 1 });
my $limite = Mojo::IOLoop->timer(10 => sub { Mojo::IOLoop->stop });
Mojo::IOLoop->start;
Mojo::IOLoop->remove($_) for $vigia, $limite;
is scalar @{$estado->leer->{historial}}, $n_antes + 1, 'el subproceso registró la ejecución de hoy';
is_deeply \@ejecutadas, [], 'el trabajo corrió en otro proceso';

ok $prog->iniciar, 'registra el temporizador con cada > 0';

done_testing();
