# Imagen de producción: Mojolicious con el servidor prefork.
FROM perl:5.42-slim
WORKDIR /app
COPY cpanfile .
RUN cpanm --notest --quiet --installdeps . && rm -rf ~/.cpanm
COPY . .
RUN useradd --system --uid 1001 app && chown -R app /app
USER app
ENV MOJO_MODE=production
EXPOSE 3000
CMD ["perl", "script/procesador_logs", "prefork", "-l", "http://*:3000"]
