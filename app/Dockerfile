# syntax=docker/dockerfile:1

# ---------- Estágio 1: instala só as dependências de produção ----------
FROM node:24-alpine AS deps
WORKDIR /app
# Copiamos primeiro só os manifests para aproveitar o cache de camadas:
# se o código mudar mas as dependências não, este passo não roda de novo.
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

# ---------- Estágio 2: imagem final, enxuta ----------
FROM node:24-alpine
# Versão injetada no build: docker build --build-arg APP_VERSION=1.2.0 .
ARG APP_VERSION=dev
ENV NODE_ENV=production \
    APP_VERSION=$APP_VERSION
WORKDIR /app

COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src

# Nunca rode como root dentro do container.
USER node

# Documenta a porta que a app escuta (não publica nada sozinho).
EXPOSE 3000

# O Docker marca o container como healthy/unhealthy com base neste comando.
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://localhost:3000/health || exit 1

# Forma exec (JSON): o node vira PID 1 e recebe o SIGTERM do `docker stop`.
CMD ["node", "src/server.js"]
