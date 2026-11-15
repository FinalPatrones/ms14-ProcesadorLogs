requires 'Mojolicious', '>= 9.50';
requires 'Digest::SHA';
requires 'Net::AMQP::RabbitMQ', '>= 2.40';    # AlarmaTecnica hacia inf02 (publisher confirms)

# Calidad (make calidad, calidad.yml): no van en la imagen de producción.
on 'develop' => sub {
  requires 'Perl::Critic';
  requires 'Perl::Tidy';
  requires 'Devel::Cover';
};
