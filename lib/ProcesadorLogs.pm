package ProcesadorLogs;
use Mojo::Base 'Mojolicious', -signatures;

# This method will run once at server start
sub startup ($self) {

  # Load configuration from config file
  my $config = $self->plugin('NotYAMLConfig');

  # Configure the application
  $self->secrets($config->{secrets});

  # Router
  my $r = $self->routes;

  # Normal route to controller
  $r->get('/')->to('Example#welcome');
  $r->get('/salud' => sub ($c) { $c->render(json => {servicio => 'ms14', estado => 'ok'}) });

  # Administración de la tubería de logs (patrón tubería y filtro, ms14).
  # inf01 expone estas rutas como /api/<ruta> con JWT; ms14 exige el rol administrador.
  my $admin = $r->under('/admin/tuberia')->to('Tuberia#autorizar');
  $admin->post('/ejecutar')->to('Tuberia#ejecutar');
  $admin->get('/estado')->to('Tuberia#estado');
  $admin->get('/respaldos')->to('Respaldos#estado');
}

1;
