use Mojo::Base -strict;
use Test::More;

use ProcesadorLogs::Pipeline::Filtro;

# La interfaz obliga a cada filtro a implementar procesar().
my $filtro = ProcesadorLogs::Pipeline::Filtro->new(id => 'x', nombre => 'X');
is $filtro->id, 'x', 'id';
eval { $filtro->procesar({}) };
like $@, qr/debe implementar procesar/, 'un filtro sin procesar() falla con un mensaje claro';

done_testing();
