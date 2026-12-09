# syntax=docker/dockerfile:1
#
# Image de production de L'Atelier du MJ (release Elixir).
#
#   docker build -t atelier_mj .
#
# L'image d'exécution reprend l'image de build pour garantir des bibliothèques
# système identiques (OpenSSL, ncurses…). Pour une image plus légère, passez une
# Debian slim de même version avec --build-arg RUNNER_IMAGE=...

ARG BUILDER_IMAGE=elixir:1.18-otp-27-slim
ARG RUNNER_IMAGE=${BUILDER_IMAGE}

# --- Fichiers tiers (OCR Tesseract.js) ------------------------------------------
FROM node:22-slim AS assets
WORKDIR /assets
COPY assets/package.json assets/package-lock.json assets/vendor.mjs ./
RUN npm ci --no-audit --no-fund && npm run vendor

# --- Build ----------------------------------------------------------------------
FROM ${BUILDER_IMAGE} AS build

RUN apt-get update -y \
  && apt-get install -y --no-install-recommends build-essential git ca-certificates \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app
ENV MIX_ENV=prod

RUN mix local.hex --force && mix local.rebar --force

COPY mix.exs mix.lock* ./
RUN mix deps.get --only $MIX_ENV
RUN mkdir config
COPY config/config.exs config/${MIX_ENV}.exs config/
RUN mix deps.compile

COPY priv priv
COPY --from=assets /priv/static/tesseract priv/static/tesseract
COPY lib lib
RUN mix compile --warnings-as-errors
# Empreintes des fichiers statiques (cache navigateur).
RUN mix phx.digest

COPY config/runtime.exs config/
COPY rel rel
RUN mix release

# --- Exécution ------------------------------------------------------------------
FROM ${RUNNER_IMAGE} AS runner

RUN apt-get update -y \
  && apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 locales ca-certificates curl poppler-utils mupdf-tools tesseract-ocr tesseract-ocr-fra chromium fonts-dejavu-core \
  && rm -rf /var/lib/apt/lists/* \
  && sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && locale-gen

ENV LANG=en_US.UTF-8 LANGUAGE=en_US:en LC_ALL=en_US.UTF-8 \
    MIX_ENV=prod PHX_SERVER=true PORT=4000 \
    UPLOAD_DIR=/app/data/uploads LOG_FILE=/app/data/logs/atelier_mj.log

WORKDIR /app
RUN useradd --system --create-home --home-dir /app --shell /usr/sbin/nologin atelier \
  && mkdir -p /app/data/uploads /app/data/logs && chown -R atelier /app

COPY --from=build --chown=atelier:root /app/_build/prod/rel/atelier_mj ./
RUN chmod +x /app/bin/docker-entrypoint

USER atelier
VOLUME ["/app/data"]
EXPOSE 4000

HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD curl -fsS http://localhost:4000/health || exit 1

# Migrations + administrateur initial, puis démarrage du serveur.
CMD ["/app/bin/docker-entrypoint"]
