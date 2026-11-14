# Calidad de ms14 en local. Lo mismo corre en GitHub Actions en los PR hacia main
# (.github/workflows/calidad.yml), dentro de la imagen perl:5.42-slim.
#   make dependencias  instala Mojolicious y las herramientas (cpanfile, fase develop)
#   make calidad       sintaxis (perl -c) + Perl::Critic + perltidy + pruebas con cobertura >= 80 %
#   make integracion   colección Postman contra ms14 en ejecución (MS14_URL)
#
# Sin Perl local: docker run --rm -v "$PWD":/app:Z -w /app perl:5.42-slim \
#   sh -c 'apt-get update -qq && apt-get install -y -qq make gcc libc6-dev && make dependencias calidad'

PERL ?= perl
MS14_URL ?= http://localhost:3000
COBERTURA_MINIMA ?= 80
FUENTES := $(shell find lib -name '*.pm') script/procesador_logs
PERL_TODO := $(FUENTES) $(shell find Test -name '*.t')

.PHONY: dependencias calidad sintaxis critic tidy pruebas integracion

dependencias:
	cpanm --notest --quiet --installdeps --with-develop .

calidad: sintaxis critic tidy pruebas

sintaxis:
	@for f in $(FUENTES); do $(PERL) -Ilib -c $$f || exit 1; done

critic:
	perlcritic lib script

tidy:
	@for f in $(PERL_TODO); do \
	  perltidy --assert-tidy -st $$f > /dev/null || { echo "Sin formato: $$f (corregir con perltidy -b -bext=/ $$f)"; exit 1; }; \
	done
	@echo "perltidy: todo con formato"

pruebas:
	rm -rf cover_db
	HARNESS_PERL_SWITCHES="-MDevel::Cover=-db,cover_db,-silent,1,+ignore,^/,+ignore,^Test/" prove -l Test/
	cover -report text cover_db | grep -E '\.pm +[0-9]|^Total'
	@cover -report text cover_db | awk '/^Total/ { if ($$NF < $(COBERTURA_MINIMA)) { print "Cobertura " $$NF " % < $(COBERTURA_MINIMA) %"; exit 1 } }'

integracion:
	npx -y newman run postman/ms14-tuberia.postman_collection.json --env-var baseUrl=$(MS14_URL)
