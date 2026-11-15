package ProcesadorLogs::Publicador;
use Mojo::Base -base, -signatures;

use Mojo::JSON qw(encode_json);
use Mojo::URL;
use Mojo::Util qw(url_unescape);

# Publica AlarmaTecnica (E30) en inf02, vhost /soporte, exchange topic acciones.eventos,
# clave de enrutamiento = tipo (S6-10b). Mensajes persistentes, message_id = eventId y
# publisher confirms: solo lo que RabbitMQ confirma (basic.ack) se da por publicado; lo
# demás queda pendiente en la salida del estado y se reintenta en la siguiente ejecución.
#
# RABBITMQ_URL_SOPORTE la escribe el rol bases_datos de inf05 en ms14.datos.env. Sin URL
# el publicador queda inactivo y las alarmas esperan en la salida.

has url      => sub { $ENV{RABBITMQ_URL_SOPORTE} };
has exchange => 'acciones.eventos';
has espera   => 10;                                                              # segundos por confirmación
has conexion => sub { require Net::AMQP::RabbitMQ; Net::AMQP::RabbitMQ->new };
has canal    => 1;

sub activo ($self) { !!length($self->url // '') }

sub _conectar ($self) {
  return $self->conexion if $self->{_conectado};
  my $url = Mojo::URL->new($self->url);
  my ($usuario, $clave) = map { url_unescape($_ // '') } split /:/, $url->userinfo // '', 2;
  my $vhost = url_unescape($url->path->to_string =~ s{^/}{}r) || '/';
  my $mq    = $self->conexion;
  $mq->connect($url->host,
    {user => $usuario, password => $clave, vhost => $vhost, port => $url->port // 5672, timeout => 10});
  $mq->channel_open($self->canal);
  $mq->confirm_select($self->canal);
  $self->{_conectado} = 1;
  return $mq;
}

# Publica los eventos uno a uno esperando su confirmación. Devuelve los eventId
# confirmados; corta en el primer rechazo o error (el resto se reintenta después).
sub publicar ($self, $eventos) {
  my @confirmados;
  return \@confirmados unless @$eventos;
  my $mq = $self->_conectar;
  for my $evento (@$eventos) {
    $mq->publish(
      $self->canal,
      $evento->{tipo},
      encode_json($evento),
      {exchange => $self->exchange},
      {
        content_type  => 'application/json',
        delivery_mode => 2,
        message_id    => $evento->{eventId},
        type          => $evento->{tipo},
        app_id        => 'ms14',
      }
    );
    my $respuesta = $mq->publisher_confirm_wait($self->espera);
    last unless $respuesta && ($respuesta->{method} // '') eq 'basic.ack';
    push @confirmados, $evento->{eventId};
  }
  return \@confirmados;
}

sub cerrar ($self) {
  return 0 unless delete $self->{_conectado};
  my $cerrada = eval { $self->conexion->disconnect; 1 };
  return $cerrada ? 1 : 0;    # una conexión ya rota no impide seguir
}

1;
