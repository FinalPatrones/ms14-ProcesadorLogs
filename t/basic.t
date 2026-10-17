use Mojo::Base -strict;

use Test::More;
use Test::Mojo;

my $t = Test::Mojo->new('ProcesadorLogs');
$t->get_ok('/')->status_is(200)->content_like(qr/Mojolicious/i);

$t->get_ok('/salud')->status_is(200)->json_is({servicio => 'ms14', estado => 'ok'});

done_testing();
