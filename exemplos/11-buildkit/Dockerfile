# syntax=docker/dockerfile:1
# Dockerfile avançado do módulo 11.
# Build context: a pasta app/ (veja os comandos no módulo e o docker-bake.hcl).

# ARG antes do primeiro FROM: vale só para as linhas FROM.
ARG NODE_MAJOR=24

# ---------- base: manifests de dependências ----------
FROM node:${NODE_MAJOR}-alpine AS base
WORKDIR /app
COPY package.json package-lock.json ./

# ---------- deps-dev: todas as dependências, com cache do npm entre builds ----------
FROM base AS deps-dev
RUN --mount=type=cache,target=/root/.npm \
    npm ci --no-audit --no-fund

# ---------- deps-prod: só produção; o .npmrc com token existe apenas durante este RUN ----------
FROM base AS deps-prod
RUN --mount=type=cache,target=/root/.npm \
    --mount=type=secret,id=npmrc,target=/root/.npmrc \
    npm ci --omit=dev --no-audit --no-fund

# ---------- dev: hot reload com node --watch ----------
FROM deps-dev AS dev
ENV NODE_ENV=development
COPY src ./src
CMD ["node", "--watch", "src/server.js"]

# ---------- test: roda a suíte; se um teste falhar, o build falha ----------
# "tests" é um build context nomeado: --build-context tests=./tests
FROM deps-dev AS test
COPY src ./src
COPY --from=tests . ./tests
RUN node --test "tests/**/*.test.js"

# ---------- prod: imagem final ----------
FROM node:${NODE_MAJOR}-alpine AS prod
# ARGs precisam ser declarados DENTRO do estágio para serem usados aqui.
ARG NODE_MAJOR
ARG APP_VERSION=dev
ENV NODE_ENV=production \
    APP_VERSION=${APP_VERSION}
LABEL org.opencontainers.image.version=${APP_VERSION} \
      org.opencontainers.image.base.name=node:${NODE_MAJOR}-alpine
WORKDIR /app
COPY --from=deps-prod /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src
USER node
EXPOSE 3000
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://localhost:3000/health || exit 1
CMD ["node", "src/server.js"]
