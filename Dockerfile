# Imagen de producción: Mojolicious con el servidor prefork.
FROM perl:5.42-slim
WORKDIR /app
COPY cpanfile .
# Net::AMQP::RabbitMQ compila rabbitmq-c: las herramientas se instalan y se quitan en la misma capa.
RUN apt-get update \
 && apt-get install -y --no-install-recommends gcc libc6-dev make \
 && cpanm --notest --quiet --installdeps . \
 && apt-get purge -y gcc libc6-dev make && apt-get autoremove -y \
 && rm -rf ~/.cpanm /var/lib/apt/lists/*
COPY . .
# db22 (volumen ms14_estado): estado de la tubería y salida de AlarmaTecnica. La carpeta
# existe con dueño app para que el volumen con nombre herede los permisos al crearse.
RUN useradd --system --uid 1001 app && chown -R app /app \
 && mkdir -p /var/lib/ms14 && chown app /var/lib/ms14
USER app
ENV MOJO_MODE=production
EXPOSE 3000
CMD ["perl", "script/procesador_logs", "prefork", "-l", "http://*:3000"]
