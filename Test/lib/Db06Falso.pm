package Db06Falso;
use Mojo::Base -strict, -signatures;

use Mojo::JSON qw(decode_json);
use Mojo::UserAgent;
use Mojolicious;

# db06 simulado para las pruebas: _index_template y _bulk con `create` (409 si el _id ya
# existe), como Elasticsearch. `falla` hace que _bulk responda 503.
sub nuevo ($class) {
  my $estado = {docs => {}, plantillas => {}, bulks => 0, falla => 0, auth => undef};
  my $app    = Mojolicious->new;
  $app->log->level('fatal');
  $app->routes->put(
    '/_index_template/:nombre' => sub ($c) {
      $estado->{plantillas}{$c->param('nombre')} = $c->req->json;
      $estado->{auth} = $c->req->url->to_abs->userinfo // $c->req->headers->authorization;
      $c->render(json => {acknowledged => \1});
    }
  );
  $app->routes->post(
    '/_bulk' => sub ($c) {
      return $c->render(status => 503, json => {error => {reason => 'db06 en mantenimiento'}}) if $estado->{falla};
      $estado->{bulks}++;
      my @lineas = grep { length } split /\n/, $c->req->body;
      my @items;
      while (my ($accion, $fuente) = splice @lineas, 0, 2) {
        my $op = decode_json($accion)->{create};
        my $id = "$op->{_index}/$op->{_id}";
        if ($estado->{docs}{$id}) {
          push @items, {create => {status => 409, error => {type => 'version_conflict_engine_exception'}}};
        }
        elsif (decode_json($fuente)->{mensaje} && decode_json($fuente)->{mensaje} eq 'rechazar') {
          push @items, {create => {status => 400, error => {reason => 'mapper_parsing_exception'}}};
        }
        else {
          $estado->{docs}{$id} = decode_json($fuente);
          push @items, {create => {status => 201}};
        }
      }
      $c->render(json => {errors => \0, items => \@items});
    }
  );
  my $ua = Mojo::UserAgent->new;
  $ua->server->app($app);
  return ($ua, $estado);
}

1;
