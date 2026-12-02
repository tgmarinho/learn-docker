# 9. Volumes e networks

Você já usou os dois no Compose.
Agora vamos entender o que acontece por baixo.

## Parte 1: Volumes

### O problema

O sistema de arquivos de um container é **efêmero**.
Ele é uma camada de escrita em cima da imagem, e essa camada some quando o container é removido.
Bancos de dados, uploads e qualquer dado que precisa sobreviver devem ficar **fora** do container.

### Tipos de montagem

| Tipo | Sintaxe | Onde ficam os dados | Uso típico |
|------|---------|---------------------|------------|
| **Volume nomeado** | `-v dados:/caminho` | Área gerenciada pelo Docker | Bancos de dados, dados de produção |
| **Bind mount** | `-v $(pwd)/src:/app/src` | Uma pasta do seu host | Desenvolvimento com hot reload, arquivos de config |
| **tmpfs** | `--tmpfs /tmp` | Memória RAM | Dados temporários e sensíveis |

Volume nomeado é gerenciado pelo Docker, portátil e é o recomendado para persistência.
Bind mount liga diretamente uma pasta sua, então qualquer mudança aparece dos dois lados.

### Prática: volume nomeado

```bash
docker volume create notas
docker run --rm -v notas:/dados alpine sh -c 'echo "persistiu" > /dados/a.txt'

# Outro container, mesmo volume: o arquivo continua lá
docker run --rm -v notas:/dados alpine cat /dados/a.txt

docker volume ls
docker volume inspect notas
docker volume rm notas
```

### Prática: Postgres com e sem volume

```bash
# SEM volume: os dados morrem com o container
docker run -d --name pg -e POSTGRES_PASSWORD=x postgres:17-alpine
until docker exec pg pg_isready -U postgres -h 127.0.0.1 >/dev/null 2>&1; do sleep 1; done   # espera o banco aceitar conexões
docker exec pg psql -U postgres -c 'create table t (id int); insert into t values (1);'
docker rm -f pg
docker run -d --name pg -e POSTGRES_PASSWORD=x postgres:17-alpine
until docker exec pg pg_isready -U postgres -h 127.0.0.1 >/dev/null 2>&1; do sleep 1; done   # espera o banco aceitar conexões
docker exec pg psql -U postgres -c 'select * from t'   # ERROR: relation "t" does not exist
docker rm -f pg

# COM volume: os dados sobrevivem
docker run -d --name pg -e POSTGRES_PASSWORD=x -v pgdata:/var/lib/postgresql/data postgres:17-alpine
until docker exec pg pg_isready -U postgres -h 127.0.0.1 >/dev/null 2>&1; do sleep 1; done   # espera o banco aceitar conexões
docker exec pg psql -U postgres -c 'create table t (id int); insert into t values (1);'
docker rm -f pg
docker run -d --name pg -e POSTGRES_PASSWORD=x -v pgdata:/var/lib/postgresql/data postgres:17-alpine
until docker exec pg pg_isready -U postgres -h 127.0.0.1 >/dev/null 2>&1; do sleep 1; done   # espera o banco aceitar conexões
docker exec pg psql -U postgres -c 'select * from t'   # 1 linha
docker rm -f pg && docker volume rm pgdata
```

### Prática: bind mount para desenvolvimento

```bash
cd app
# Monta o código local por cima do código da imagem e usa o watch do Node
docker run --rm -it -p 8080:3000 -v "$(pwd)/src:/app/src" learn-docker:1.0 node --watch src/server.js
```

Em outro terminal, edite a mensagem em `app/src/server.js` e salve.
O Node reinicia sozinho e `curl localhost:8080` já mostra a mudança, sem rebuild.

### Backup de um volume

```bash
# Gera um .tar.gz do volume db-data do Compose na pasta atual
docker run --rm -v app_db-data:/origem -v "$(pwd)":/backup alpine \
  tar czf /backup/db-backup.tar.gz -C /origem .
```

## Parte 2: Networks

### Definições

Cada container tem sua própria interface de rede.
**Networks** definem quais containers conseguem conversar entre si.

| Driver | O que faz |
|--------|-----------|
| `bridge` (padrão) | Rede privada no host. Containers na mesma bridge se comunicam. |
| `host` | O container usa a rede do host diretamente, sem isolamento (Linux). |
| `none` | Sem rede. |
| `overlay` | Rede entre vários hosts (Swarm). |

Regra de ouro: **numa rede criada por você (user-defined bridge), os containers se encontram pelo nome**, graças ao DNS interno do Docker.
Na rede `bridge` padrão, isso **não** acontece.
É por isso que o Compose sempre cria uma rede para o projeto.

### Prática: DNS e isolamento

```bash
docker network create minha-rede

# A app entra na rede com o nome "api" e SEM publicar porta
docker run -d --name api --network minha-rede learn-docker:1.0

# Um container na mesma rede acessa pelo nome
docker run --rm --network minha-rede alpine wget -qO- http://api:3000/health

# Um container fora da rede não enxerga
docker run --rm alpine wget -T 3 -qO- http://api:3000/health   # bad address 'api'

docker network ls
docker network inspect minha-rede     # veja os containers conectados e seus IPs

docker rm -f api
docker network rm minha-rede
```

### Prática: app + banco na mão (o que o Compose faz por você)

```bash
docker network create backend
docker volume create db-data

docker run -d --name db --network backend \
  -e POSTGRES_USER=app -e POSTGRES_PASSWORD=app -e POSTGRES_DB=app \
  -v db-data:/var/lib/postgresql/data postgres:17-alpine

docker run -d --name web --network backend -p 8080:3000 \
  -e DATABASE_URL=postgres://app:app@db:5432/app learn-docker:1.0

curl localhost:8080    # "storage": "postgres"

docker rm -f web db
docker network rm backend
docker volume rm db-data
```

Compare com o `compose.yaml`: é exatamente isso, em formato declarativo.

### Separando redes por camada

Um padrão comum em produção:

```yaml
services:
  proxy:
    networks: [frontend]
  app:
    networks: [frontend, backend]
  db:
    networks: [backend]    # o proxy nunca enxerga o banco
```

### Portas: publicadas vs internas

- **Entre containers** na mesma rede: use o nome e a porta **interna** (`db:5432`), sem `-p`.
- **Do host para o container**: só com porta publicada (`-p 8080:3000`).
- Publique apenas o que precisa ser acessado de fora.
  Para expor só localmente, use `-p 127.0.0.1:8080:3000`.

## Exercício

1. Refaça o experimento do Postgres com e sem volume e explique o resultado.
2. Rode a app com bind mount e `node --watch` e altere a mensagem sem rebuildar a imagem.
3. Suba app + banco na mão (sem Compose) usando rede e volume, e depois compare com o `compose.yaml`.
4. Crie as redes `frontend` e `backend` e prove, com `wget`, que um container só na `frontend` não alcança o banco.

## Erros comuns

- Guardar dados importantes no container sem volume e perdê-los no próximo `docker rm`.
- Usar a rede `bridge` padrão e esperar que os containers se achem pelo nome.
- Publicar a porta do banco sem necessidade.
- Bind mount sobrescrevendo uma pasta da imagem (ex.: montar a raiz do projeto em `/app` esconde o `node_modules` que foi instalado na imagem).
- `all predefined address pools have been fully subnetted`: muitas redes criadas.
  Limpe as que não estão em uso com `docker network prune`.

## Fim do nível básico 🎉

Você saiu do "na minha máquina funciona" até uma imagem publicada por CI e rodando em produção com dados persistentes.
Com isso você já consegue colocar uma aplicação pequena no ar com segurança razoável.

No nível intermediário você vai aprofundar o dia a dia: Compose avançado, BuildKit, imagens mínimas, segurança em runtime, logs e debug.

⬅️ Anterior: [8. Deploy](08-deploy.md) · ➡️ Próximo: [10. Compose avançado](../intermediario/10-compose-avancado.md)
