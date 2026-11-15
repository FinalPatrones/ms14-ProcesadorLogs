package ProcesadorLogs::Indexador;
use Mojo::Base -base, -signatures;

use Mojo::JSON qw(encode_json);
use Mojo::URL;
use Mojo::UserAgent;

# Sumidero de la tubería: indexa los documentos en db06 Elasticsearch, un índice por día
# (logs-AAAA.MM.DD), con la API _bulk (S6-10b).
#
# Cada documento usa como _id el identificador determinista de su línea y la operación
# `create`: reprocesar un día no duplica nada (Elasticsearch responde 409 a lo que ya
# existe y se cuenta como repetido). Por eso el usuario ms14 de db06 solo necesita
# create_doc, igual que ms09 en auditoria-* (append-only).
#
# Credenciales del rol bases_datos de inf05 (ms14.datos.env): ELASTICSEARCH_URL,
# ELASTICSEARCH_USER y ELASTICSEARCH_PASSWORD. Sin URL el indexador queda inactivo.

has url     => sub { $ENV{ELASTICSEARCH_URL} };
has usuario => sub { $ENV{ELASTICSEARCH_USER} };
has clave   => sub { $ENV{ELASTICSEARCH_PASSWORD} };
has prefijo => 'logs-';
has ua      => sub { Mojo::UserAgent->new(connect_timeout => 5, request_timeout => 120) };

# Contadores de la ejecución en curso.
has nuevos    => 0;
has repetidos => 0;
has fallidos  => 0;
has indices   => sub { {} };
has 'primer_error';

my $PLANTILLA = 'acciones-ud-logs';

sub activo ($self) { !!length($self->url // '') }

sub _url ($self, $ruta) {
  my $url = Mojo::URL->new($self->url)->path($ruta);
  $url->userinfo($self->usuario . ':' . $self->clave) if length($self->usuario // '');
  return $url;
}

# Plantilla de logs-AAAA.MM.DD: un shard, sin réplicas (un nodo) y el mapeo del esquema
# común. Prioridad 500 para no chocar con la plantilla logs-*-* que trae Elasticsearch.
sub asegurar_plantilla ($self) {
  return if $self->{_plantilla}++;
  my $palabra = {type => 'keyword'};
  my $res     = $self->ua->put(
    $self->_url("/_index_template/$PLANTILLA") => json => {
      index_patterns => ["${\ $self->prefijo}20*"],
      priority       => 500,
      template       => {
        settings => {number_of_shards => 1, number_of_replicas => 0},
        mappings => {
          dynamic    => 'false',
          properties => {
            '@timestamp'    => {type => 'date'},
            fecha           => {type => 'date', format => 'yyyy-MM-dd'},
            servicio        => $palabra,
            componente      => $palabra,
            proceso         => $palabra,
            tipo_componente => $palabra,
            dominio         => $palabra,
            nivel           => $palabra,
            categoria       => $palabra,
            formato         => $palabra,
            usuario         => $palabra,
            traceId         => $palabra,
            evento          => $palabra,
            mensaje         => {type       => 'text'},
            http            => {properties => {estado => {type => 'short'}, metodo => $palabra, ruta => $palabra}},
            origen          => {properties => {archivo => $palabra, linea => {type => 'integer'}}},
          },
        },
      },
    }
  )->result;
  die 'db06 rechazó la plantilla de logs-*: ' . $res->code . ' ' . _razon($res) . "\n" unless $res->is_success;
}

# Indexa un lote. Devuelve { nuevos, repetidos, fallidos }. Un error HTTP o de conexión
# corta la ejecución con die (la tubería lo registra como fallo de indexación).
sub indexar ($self, $docs) {
  return {nuevos => 0, repetidos => 0, fallidos => 0} unless @$docs;
  $self->asegurar_plantilla;

  my $cuerpo = '';
  for my $doc (@$docs) {
    my %fuente = map { $_ => $doc->{$_} } grep { defined $doc->{$_} } keys %$doc;    # sin campos vacíos
    my $id     = delete $fuente{id};
    $fuente{'@timestamp'} = delete $fuente{hora};
    my $indice = $self->prefijo . ($fuente{fecha} =~ tr/-/./r);
    $self->indices->{$indice}++;
    $cuerpo .= encode_json({create => {_index => $indice, _id => $id}}) . "\n" . encode_json(\%fuente) . "\n";
  }

  my $res = $self->ua->post($self->_url('/_bulk') => {'Content-Type' => 'application/x-ndjson'} => $cuerpo)->result;
  die 'db06 respondió ' . $res->code . ' a _bulk: ' . _razon($res) . "\n" unless $res->is_success;

  my %r = (nuevos => 0, repetidos => 0, fallidos => 0);
  for my $item (@{$res->json->{items} // []}) {
    my $op = $item->{create} // {};
    if    (($op->{status} // 0) == 201) { $r{nuevos}++ }
    elsif (($op->{status} // 0) == 409) { $r{repetidos}++ }
    else {
      $r{fallidos}++;
      $self->primer_error($op->{error}{reason} // "estado $op->{status}") unless defined $self->primer_error;
    }
  }
  $self->nuevos($self->nuevos + $r{nuevos});
  $self->repetidos($self->repetidos + $r{repetidos});
  $self->fallidos($self->fallidos + $r{fallidos});
  return \%r;
}

sub resumen ($self) {
  return {
    activa    => $self->activo ? \1 : \0,
    nuevos    => $self->nuevos,
    repetidos => $self->repetidos,
    fallidos  => $self->fallidos,
    indices   => [sort keys %{$self->indices}],
    (defined $self->primer_error ? (error => $self->primer_error) : ()),
  };
}

sub _razon ($res) {
  my $json = eval { $res->json } // {};
  return ref $json eq 'HASH' && ref $json->{error} eq 'HASH'
    ? ($json->{error}{reason} // $json->{error}{type} // '')
    : substr($res->body // '', 0, 200);
}

1;
