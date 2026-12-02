#!/usr/bin/env bash
# Deploy blue-green: sobe a nova versão na cor ociosa, espera ficar saudável,
# troca o proxy e só então desliga a cor antiga.
#
# Uso:
#   ./deploy.sh 2.0.0             # deploy normal
#   ./deploy.sh 3.0.0 --quebrada  # simula uma release com bug (health check falha)
#
# Para recomeçar do zero: docker compose down && rm -rf .env caddy
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:?uso: ./deploy.sh <versão> [--quebrada]}"
FAIL=false
[ "${2:-}" = "--quebrada" ] && FAIL=true
IMAGE="${IMAGE:-learn-docker}"
HEALTH_TIMEOUT=40

touch .env
get() { grep "^$1=" .env | cut -d= -f2- || true; }
set_var() {
  grep -v "^$1=" .env > .env.tmp || true
  echo "$1=$2" >> .env.tmp
  mv .env.tmp .env
}
render_caddyfile() {
  mkdir -p caddy
  sed "s/{{UPSTREAM}}/$1/" Caddyfile.template > caddy/Caddyfile.tmp
  mv caddy/Caddyfile.tmp caddy/Caddyfile
}
health_of() {
  local id
  id="$(docker compose ps -q "$1")"
  [ -n "$id" ] && docker inspect -f '{{.State.Health.Status}}' "$id" || echo "missing"
}

ACTIVE="$(get ACTIVE)"
if [ -z "$ACTIVE" ]; then
  # Primeiro deploy: sobe blue e o proxy, sem troca.
  echo "==> Primeiro deploy: blue com $VERSION"
  docker build -q --build-arg APP_VERSION="$VERSION" -t "$IMAGE:$VERSION" ../../app >/dev/null
  set_var BLUE_VERSION "$VERSION"; set_var BLUE_FAIL "$FAIL"; set_var ACTIVE blue
  render_caddyfile blue
  docker compose up -d --wait proxy blue
  echo "==> No ar: blue $VERSION"
  exit 0
fi

if [ "$ACTIVE" = blue ]; then IDLE=green; else IDLE=blue; fi
IDLE_UPPER="$(echo "$IDLE" | tr '[:lower:]' '[:upper:]')"
PREV_VERSION="$(get "${IDLE_UPPER}_VERSION")"
PREV_FAIL="$(get "${IDLE_UPPER}_FAIL")"

echo "==> 1/4 Build da imagem $IMAGE:$VERSION"
docker build -q --build-arg APP_VERSION="$VERSION" -t "$IMAGE:$VERSION" ../../app >/dev/null

echo "==> 2/4 Subindo $IDLE com $VERSION (ativo continua: $ACTIVE)"
set_var "${IDLE_UPPER}_VERSION" "$VERSION"
set_var "${IDLE_UPPER}_FAIL" "$FAIL"
docker compose up -d --no-deps "$IDLE"

echo "==> 3/4 Esperando $IDLE ficar healthy (até ${HEALTH_TIMEOUT}s)"
STATUS=starting
for _ in $(seq "$HEALTH_TIMEOUT"); do
  STATUS="$(health_of "$IDLE")"
  [ "$STATUS" = healthy ] || [ "$STATUS" = unhealthy ] && break
  sleep 1
done

if [ "$STATUS" != healthy ]; then
  echo "!!! $IDLE ficou '$STATUS'. Deploy ABORTADO: o proxy continua em $ACTIVE."
  docker compose stop "$IDLE" >/dev/null 2>&1
  set_var "${IDLE_UPPER}_VERSION" "${PREV_VERSION:-1.0.0}"
  set_var "${IDLE_UPPER}_FAIL" "${PREV_FAIL:-false}"
  exit 1
fi

echo "==> 4/4 Trocando o proxy para $IDLE e desligando $ACTIVE"
render_caddyfile "$IDLE"
# reload é gracioso: conexões em andamento terminam na configuração antiga.
docker compose exec -T proxy caddy reload --config /etc/caddy/Caddyfile >/dev/null 2>&1 \
  || { echo "!!! caddy reload falhou"; exit 1; }
set_var ACTIVE "$IDLE"
sleep 2   # tempo para as últimas requisições do antigo terminarem
docker compose stop "$ACTIVE" >/dev/null 2>&1

echo "==> No ar: $IDLE $VERSION (para voltar: ./deploy.sh <versão anterior>)"
