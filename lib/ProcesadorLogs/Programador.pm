package ProcesadorLogs::Programador;
use Mojo::Base -base, -signatures;

use Fcntl      qw(:flock);
use Mojo::File qw(path);
use Mojo::IOLoop;
use Mojo::Log;
use POSIX       qw(strftime);
use Time::Local qw(timegm);
use ProcesadorLogs::Ejecucion;
use ProcesadorLogs::Estado;

# Ejecución automática de la tubería (S6-10b): cada MS14_CADA_SEGUNDOS procesa el día en
# curso (UTC) y, en la primera hora del día, también el anterior para cerrarlo. Reprocesar
# no duplica en db06 ni vuelve a avisar una alarma (ids deterministas).
#
# El servidor prefork tiene varios workers y cada uno hereda el temporizador. Un candado de
# archivo (flock sin espera) deja pasar a uno solo, y la hora de la última ejecución
# programada (en el estado) evita correr más seguido que lo configurado. El trabajo va en un
# subproceso para no bloquear al worker.
#
# MS14_CADA_SEGUNDOS: 900 en producción por defecto; 0 lo apaga (desarrollo y pruebas).

has cada => sub {
  my $valor = $ENV{MS14_CADA_SEGUNDOS};
  return $valor + 0 if defined $valor && $valor =~ /^\d+$/;
  return ($ENV{MOJO_MODE} // '') eq 'production' ? 900 : 0;
};
has candado  => sub { ($ENV{MS14_ESTADO} // '/tmp/ms14-estado.json') . '.programador' };
has estado   => sub { ProcesadorLogs::Estado->new };
has ejecutor => sub {
  sub ($fecha) { ProcesadorLogs::Ejecucion->new->ejecutar($fecha, origen => 'programada') }
};
has log   => sub { Mojo::Log->new };
has reloj => sub {
  sub { time }
};

# Registra el temporizador en el loop (cada minuto revisa si toca).
sub iniciar ($self) {
  return 0 if $self->cada <= 0;
  Mojo::IOLoop->recurring(60 => sub { $self->revisar });
  return 1;
}

# Días a procesar ahora: hoy y, antes de la 01:00 UTC, también ayer.
sub fechas ($self) {
  my $ahora = $self->reloj->();
  my @t     = gmtime $ahora;
  my @dias  = (strftime('%Y-%m-%d', @t));
  unshift @dias, strftime('%Y-%m-%d', gmtime($ahora - 86_400)) if $t[2] < 1;
  return @dias;
}

# ¿Pasó el intervalo desde la última ejecución programada?
sub toca ($self) {
  my $ultima = $self->estado->leer->{programada} or return 1;
  my ($a, $m, $d, $h, $mi, $s) = $ultima =~ /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})/ or return 1;
  return $self->reloj->() - timegm($s, $mi, $h, $d, $m - 1, $a) >= $self->cada;
}

# Si toca y nadie más lo está haciendo, ejecuta los días en un subproceso. Devuelve 1 si
# arrancó (o terminó, con $sincrono) una ejecución.
sub revisar ($self, $sincrono = 0) {
  return 0 unless $self->toca;
  open my $fh, '>>', $self->candado or return 0;    ## no critic (InputOutput::RequireBriefOpen)
  unless (flock $fh, LOCK_EX | LOCK_NB) {
    close $fh;
    return 0;
  }
  my @fechas  = $self->fechas;
  my $trabajo = sub { $self->ejecutor->($_) for @fechas; scalar @fechas };
  if ($sincrono) {
    $trabajo->();
    close $fh;
    return 1;
  }
  Mojo::IOLoop->subprocess->run_p($trabajo)
    ->catch(sub ($e) { $self->log->error("Tubería programada: $e") })
    ->finally(sub { close $fh });
  return 1;
}

1;
