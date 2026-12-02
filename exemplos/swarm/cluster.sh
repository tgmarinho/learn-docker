#!/usr/bin/env bash
# Laboratório de Docker Swarm na sua máquina.
#
# Cria um cluster de 3 nós usando containers "Docker-in-Docker" (docker:dind):
# cada container roda o seu próprio Docker Engine e faz o papel de uma máquina.
#
#   ./cluster.sh up       cria a rede, sobe os nós e forma o cluster
#   ./cluster.sh status   mostra os nós do cluster
#   ./cluster.sh down     apaga tudo que o laboratório criou
#
# Variáveis opcionais:
#   LAB_PREFIX    prefixo dos nomes no host (padrão: swarm-)
#   WORKERS       quantidade de workers (padrão: 2)
#   HTTP_PORT     porta do host ligada à porta 8080 do manager (padrão: 8080)
#   PROXY_PORT    porta do host ligada à porta 80 do manager (padrão: 8000)
#   SWARM_SUBNET  subnet da rede do laboratório, ex.: 10.99.0.0/24
#                 (use se aparecer "all predefined address pools have been fully subnetted")
#   DIND_IMAGE    imagem dos nós (padrão: docker:29-dind)
set -euo pipefail

LAB_PREFIX="${LAB_PREFIX:-swarm-}"
WORKERS="${WORKERS:-2}"
HTTP_PORT="${HTTP_PORT:-8080}"
PROXY_PORT="${PROXY_PORT:-8000}"
SWARM_SUBNET="${SWARM_SUBNET:-}"
DIND_IMAGE="${DIND_IMAGE:-docker:29-dind}"

NETWORK="${LAB_PREFIX}lab"
MANAGER="${LAB_PREFIX}manager"
GATEWAY="${LAB_PREFIX}gateway"
# Raiz do repositório, montada em /lab (somente leitura) dentro de cada nó.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

workers() {
  for i in $(seq 1 "$WORKERS"); do echo "${LAB_PREFIX}worker${i}"; done
}

start_node() {
  local name="$1" hostname="$2"
  shift 2
  echo "-> subindo o nó ${name}"
  docker run -d --privileged \
    --name "$name" --hostname "$hostname" \
    --network "$NETWORK" \
    --label learn-docker.lab=swarm \
    -v "${REPO_ROOT}:/lab:ro" \
    "$@" \
    "$DIND_IMAGE" >/dev/null
}

wait_docker() {
  local name="$1"
  for _ in $(seq 1 60); do
    if docker exec "$name" docker info >/dev/null 2>&1; then return 0; fi
    sleep 1
  done
  echo "O Docker do nó ${name} não respondeu a tempo" >&2
  exit 1
}

up() {
  if docker container inspect "$MANAGER" >/dev/null 2>&1; then
    echo "O laboratório já existe. Use: $0 status (ou $0 down para recriar)"
    exit 0
  fi

  echo "-> criando a rede ${NETWORK}"
  if [ -n "$SWARM_SUBNET" ]; then
    docker network create --subnet "$SWARM_SUBNET" --label learn-docker.lab=swarm "$NETWORK" >/dev/null
  else
    docker network create --label learn-docker.lab=swarm "$NETWORK" >/dev/null
  fi

  start_node "$MANAGER" manager
  for w in $(workers); do start_node "$w" "${w#"$LAB_PREFIX"}"; done

  # Porta de entrada do host para o cluster.
  # No Docker Desktop, uma porta publicada direto no nó chega com um IP de fora da
  # rede do laboratório, e o routing mesh não consegue devolver a resposta das
  # réplicas que estão em outros nós. O gateway (socat) repassa as conexões a partir
  # de dentro da rede, como faria um load balancer na frente de um cluster real.
  echo "-> subindo o gateway ${GATEWAY} (localhost:${HTTP_PORT} e localhost:${PROXY_PORT})"
  docker run -d --name "$GATEWAY" \
    --network "$NETWORK" \
    --label learn-docker.lab=swarm \
    -p "${HTTP_PORT}:8080" -p "${PROXY_PORT}:80" \
    --entrypoint sh alpine/socat -c \
    "socat tcp-listen:8080,fork,reuseaddr tcp:${MANAGER}:8080 & socat tcp-listen:80,fork,reuseaddr tcp:${MANAGER}:80" >/dev/null

  wait_docker "$MANAGER"
  for w in $(workers); do wait_docker "$w"; done

  echo "-> iniciando o Swarm no manager"
  local manager_ip
  manager_ip="$(docker container inspect -f "{{(index .NetworkSettings.Networks \"$NETWORK\").IPAddress}}" "$MANAGER")"
  # --default-addr-pool: faixa usada pelas redes overlay, separada da rede do laboratório.
  docker exec "$MANAGER" docker swarm init \
    --advertise-addr "$manager_ip" \
    --default-addr-pool 10.20.0.0/16 >/dev/null

  local token
  token="$(docker exec "$MANAGER" docker swarm join-token -q worker)"
  for w in $(workers); do
    echo "-> ${w} entrando no cluster como worker"
    docker exec "$w" docker swarm join --token "$token" "${manager_ip}:2377" >/dev/null
  done

  status
  cat <<EOF

Pronto! Rode os comandos do Swarm DENTRO do manager:

  docker exec ${MANAGER} docker node ls

Dica: crie um atalho para esta sessão do terminal:

  alias sw='docker exec -i ${MANAGER} docker'
  sw node ls

O repositório está montado em /lab dentro dos nós.
Portas publicadas no Swarm: 8080 -> localhost:${HTTP_PORT} e 80 -> localhost:${PROXY_PORT}.
EOF
}

status() {
  docker exec "$MANAGER" docker node ls
}

down() {
  echo "-> removendo o gateway, os nós e seus volumes"
  docker rm -fv "$GATEWAY" "$MANAGER" $(workers) >/dev/null 2>&1 || true
  echo "-> removendo a rede ${NETWORK}"
  docker network rm "$NETWORK" >/dev/null 2>&1 || true
  echo "Laboratório removido."
}

case "${1:-}" in
  up) up ;;
  status) status ;;
  down) down ;;
  *)
    echo "Uso: $0 {up|status|down}"
    exit 1
    ;;
esac
