# Docker cheatsheet

## Imagens

```bash
docker build -t nome:tag .            # builda a partir do Dockerfile da pasta
docker images                         # lista imagens
docker tag origem:tag destino:tag     # nova tag para a mesma imagem
docker history nome:tag               # camadas
docker rmi nome:tag                   # remove imagem
docker pull nome:tag / docker push nome:tag
docker image prune                    # remove imagens sem tag
```

## Containers

```bash
docker run -d --name web -p 8080:3000 -e CHAVE=valor nome:tag
docker run --rm -it imagem sh         # container descartável com shell
docker ps / docker ps -a              # rodando / todos
docker logs -f web                    # logs em tempo real
docker exec -it web sh                # entra no container
docker inspect web                    # metadados em JSON
docker stats                          # CPU e memória
docker cp web:/caminho ./local        # copia arquivos
docker stop web / docker start web / docker restart web
docker rm -f web                      # para e remove
```

## Compose

```bash
docker compose up -d --build --wait   # builda, sobe e espera ficar healthy
docker compose ps
docker compose logs -f app
docker compose exec app sh
docker compose down                   # remove containers e redes
docker compose down -v                # ...e também os volumes
docker compose pull                   # baixa imagens novas
docker compose config                 # arquivo final resolvido
```

## Volumes e redes

```bash
docker volume create / ls / inspect / rm nome
docker run -v volume:/caminho ...     # volume nomeado
docker run -v "$(pwd)":/caminho ...   # bind mount
docker network create / ls / inspect / rm nome
docker run --network nome ...
```

## Registry

```bash
docker login [ghcr.io]
docker tag app:1.0 ghcr.io/usuario/app:1.0
docker push ghcr.io/usuario/app:1.0
docker buildx build --platform linux/amd64,linux/arm64 -t ghcr.io/usuario/app:1.0 --push .
```

## Swarm

```bash
docker swarm init                     # vira manager
docker swarm join-token worker        # comando para os workers entrarem
docker node ls                        # nós do cluster
docker node update --availability drain NOME
docker service create --name web --replicas 3 -p 8080:3000 IMAGEM
docker service ls / ps web / logs web
docker service scale web=5
docker service update --image IMAGEM:2 web
docker service rollback web
printf 'valor' | docker secret create nome -
docker stack deploy -c stack.yaml app
docker stack services app / ps app / rm app
```

## Limpeza

```bash
docker system df                      # uso de disco
docker container prune                # containers parados
docker image prune -a                 # imagens não usadas por nenhum container
docker volume prune                   # volumes não usados (cuidado: dados!)
docker network prune                  # redes não usadas
docker system prune                   # tudo acima, menos volumes
```
