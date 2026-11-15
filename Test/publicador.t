use Mojo::Base -strict, -signatures;
use Test::More;

use ProcesadorLogs::Publicador;

# Conexión falsa con la interfaz de Net::AMQP::RabbitMQ que usa el publicador.
package AmqpFalso {
  use Mojo::Base -base, -signatures;
  has publicados => sub { [] };
  has respuestas => sub { [] };
  has 'conectado';
  sub connect        ($self, $host, $op) { $self->conectado({host => $host, %$op}) }
  sub channel_open   ($self, $canal)     { $self->{canal}   = $canal }
  sub confirm_select ($self, $canal)     { $self->{confirm} = $canal }

  sub publish ($self, $canal, $clave, $cuerpo, $op, $props) {
    push @{$self->publicados}, {canal => $canal, clave => $clave, cuerpo => $cuerpo, op => $op, props => $props};
  }
  sub publisher_confirm_wait ($self, $espera) { shift @{$self->respuestas} }
  sub disconnect             ($self)          { $self->{cerrado}++ }
}

ok !ProcesadorLogs::Publicador->new(url => undef)->activo, 'sin URL queda inactivo';

my $mq  = AmqpFalso->new(respuestas => [{method => 'basic.ack'}, {method => 'basic.ack'}, {method => 'basic.nack'}]);
my $pub = ProcesadorLogs::Publicador->new(url => 'amqp://ms14:cl%40ve@inf02:5672/%2Fsoporte', conexion => $mq);
ok $pub->activo, 'activo con URL';
is_deeply $pub->publicar([]), [], 'nada que publicar';

my @eventos = map { {eventId => "e$_", tipo => 'AlarmaTecnica', componente => 'ms04'} } 1 .. 4;
is_deeply $pub->publicar(\@eventos), ['e1', 'e2'], 'confirma hasta el primer nack';
is_deeply $mq->conectado,
  {host => 'inf02', user => 'ms14', password => 'cl@ve', vhost => '/soporte', port => 5672, timeout => 10},
  'conecta al vhost /soporte con el usuario de inf05';
is $mq->{confirm}, 1, 'publisher confirms activos';
my $p = $mq->publicados->[0];
is $p->{clave},                'AlarmaTecnica',    'clave de enrutamiento = tipo';
is $p->{op}{exchange},         'acciones.eventos', 'exchange topic';
is $p->{props}{message_id},    'e1',               'message_id = eventId';
is $p->{props}{delivery_mode}, 2,                  'persistente';
like $p->{cuerpo}, qr/"componente":"ms04"/, 'cuerpo JSON';
is scalar @{$mq->publicados}, 3, 'no sigue después del rechazo';

# Sin confirmación (timeout): no se da por publicado. Reusa la conexión.
is_deeply $pub->publicar([$eventos[3]]), [], 'timeout sin confirmar';
$pub->cerrar;
is $mq->{cerrado}, 1, 'cierra la conexión';
$pub->cerrar;
is $mq->{cerrado}, 1, 'cerrar dos veces no falla';

done_testing();
