# 6. Docker Compose

## Definição

Docker Compose descreve uma aplicação com vários containers em um único arquivo YAML (`compose.yaml`).
Em vez de decorar vários `docker run` cheios de flags, você declara o estado desejado e roda `docker compose up`.

**Serviço**: cada container declarado no arquivo (ex.: `app`, `db`).
**Projeto**: o conjunto de serviços, redes e volumes.
Por padrão, o nome do projeto é o nome da pasta.

O Compose cria automaticamente uma rede para o projeto, e **cada serviço é acessível pelo nome** pelos outros serviços.
Por isso a app conecta no banco usando o host `db`.

## O compose da app

Abra [`app/compose.yaml`](../app/compose.yaml):

```yaml
services:
  app:
    build: .                          # builda a partir do Dockerfile da pasta
    image: learn-docker:dev           # nome da imagem gerada
    ports:
      - "${APP_PORT:-3000}:3000"      # porta do host configurável, padrão 3000
    environment:
      APP_NAME: learn-docker-compose
      DATABASE_URL: postgres://app:app@db:5432/app   # "db" é o nome do serviço
    depends_on:
      db:
        condition: service_healthy    # só sobe quando o banco estiver pronto
    networks:
      - backend
    restart: unless-stopped

  db:
    image: postgres:17-alpine
    environment:
      POSTGRES_USER: app
      POSTGRES_PASSWORD: app
      POSTGRES_DB: app
    volumes:
      - db-data:/var/lib/postgresql/data   # dados persistem fora do container
    networks:
      - backend
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U app -d app"]
      interval: 5s
      timeout: 3s
      retries: 10
      start_period: 30s
    restart: unless-stopped

volumes:
  db-data:

networks:
  backend:
```

Pontos importantes:

- `depends_on` sozinho só garante a **ordem** de start.
  Com `condition: service_healthy`, o Compose espera o health check do banco passar.
- `${APP_PORT:-3000}` lê a variável `APP_PORT` do ambiente ou de um arquivo `.env` na mesma pasta, com 3000 como padrão.
- O banco **não** publica porta no host.
  Só a app enxerga o banco, pela rede `backend`.

## Prática

```bash
cd app

# Builda (se preciso) e sobe tudo em background, esperando ficar healthy
docker compose up -d --build --wait

docker compose ps            # status dos serviços
curl localhost:3000          # agora "storage": "postgres"
curl localhost:3000

docker compose logs -f app   # logs de um serviço
docker compose logs          # logs de todos
```

### Entrar nos serviços

```bash
docker compose exec app sh
docker compose exec db psql -U app -c 'select count(*) from visits'
docker compose exec app getent hosts db   # resolução de DNS pelo nome do serviço
```

### Persistência

```bash
docker compose down          # remove containers e rede, MAS mantém o volume
docker compose up -d --wait
curl localhost:3000          # o contador continua de onde parou

docker compose down -v       # remove também os volumes: dados apagados
```

### Outros comandos

```bash
docker compose build              # só builda
docker compose up -d --build app  # rebuilda e recria só a app
docker compose restart app
docker compose stop
docker compose start
docker compose config             # mostra o arquivo final já com variáveis resolvidas
docker compose up -d --scale app=2  # (precisa remover o mapeamento fixo de porta)
```

### Porta ocupada?

Se a 3000 já estiver em uso na sua máquina:

```bash
APP_PORT=3333 docker compose up -d --wait
curl localhost:3333
```

Ou crie um arquivo `app/.env` com `APP_PORT=3333`.

## Exercício

1. Suba o projeto, gere algumas visitas e confirme o total direto no Postgres com `psql`.
2. Faça `docker compose down` e `up` de novo e confirme que os dados persistiram.
   Depois faça `down -v` e confirme que zeraram.
3. Adicione um serviço `adminer` (imagem `adminer`, porta `8081:8080`) na rede `backend` e acesse o banco pelo navegador em `localhost:8081` (servidor: `db`, usuário/senha/banco: `app`).
4. Tire o `condition: service_healthy`, rode `docker compose down -v && docker compose up -d` e veja nos logs da app as tentativas de conexão.

## Erros comuns

- Usar `localhost` para conectar em outro serviço.
  Dentro de um container, `localhost` é o próprio container.
  Use o **nome do serviço** (`db`).
- Achar que `depends_on` simples espera o banco ficar pronto.
  Ele só espera o container **iniciar**.
- Mudar o código e rodar `docker compose up -d` sem `--build`: a imagem antiga continua em uso.
- Rodar `down -v` sem querer e perder os dados do banco local.
- `all predefined address pools have been fully subnetted`: o Docker esgotou as faixas de IP para redes.
  Remova redes que não estão em uso com `docker network prune`.

⬅️ Anterior: [5. Entrar no container](05-entrar-no-container.md) · ➡️ Próximo: [7. Registry](07-registry.md)
