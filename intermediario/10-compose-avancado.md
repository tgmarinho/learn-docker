# 10. Compose avançado

No básico, um `compose.yaml` resolveu tudo.
No dia a dia, você precisa de mais: configurações diferentes para dev e produção, serviços opcionais, segredos fora do YAML e um ciclo de desenvolvimento sem rebuild a cada mudança.

Os arquivos deste módulo estão em [`exemplos/10-compose-avancado/`](../exemplos/10-compose-avancado/).

## Definições

**Merge de arquivos**: o Compose aceita vários arquivos (`-f a.yaml -f b.yaml`).
Os seguintes sobrescrevem ou complementam os anteriores, campo a campo.

**`compose.override.yaml`**: se existir na pasta e você **não** passar `-f`, ele é carregado automaticamente por cima do `compose.yaml`.
É o lugar natural para ajustes de desenvolvimento.

**Profiles**: marcam serviços opcionais.
Um serviço com `profiles: [tools]` só sobe com `--profile tools`.

**Interpolação**: `${VAR}` e `${VAR:-padrão}` no YAML são substituídos pelo Compose antes de criar qualquer container.
Os valores vêm do seu shell ou do arquivo `.env` da pasta.

**`env_file`**: lista de arquivos cujas variáveis são entregues **ao container**.
Não confunda com o `.env`, que serve para **interpolar o YAML**.

**Secrets**: arquivos montados em `/run/secrets/<nome>` dentro do container.
O segredo não aparece no `docker inspect` nem no `env` do container.

**`include`**: importa outro arquivo Compose inteiro (serviços, volumes, secrets) como se fosse parte do projeto.

**`extends`**: um serviço herda a definição de outro serviço e sobrescreve só o que precisa.

**Extension fields (`x-`)**: chaves que começam com `x-` são ignoradas pelo Compose.
Combinadas com âncoras YAML (`&nome` e `*nome`), evitam repetir blocos.

**`develop.watch`**: o `docker compose watch` observa arquivos do host e sincroniza, reinicia ou rebuilda o serviço automaticamente.

## O arquivo principal

[`compose.yaml`](../exemplos/10-compose-avancado/compose.yaml), resumido:

```yaml
name: compose-avancado

include:
  - db.yaml                      # serviço db, volume e secrets vêm de outro arquivo

x-restart: &restart              # bloco reaproveitável
  restart: unless-stopped

x-healthcheck-http: &healthcheck-http
  interval: 10s
  timeout: 3s
  retries: 3
  start_period: 5s

services:
  app:
    <<: *restart                 # "cola" o bloco x-restart aqui
    build:
      context: ../../app
      args:
        APP_VERSION: ${APP_VERSION:-dev}
    image: learn-docker:${APP_VERSION:-dev}
    ports:
      - "${APP_PORT:-3000}:3000"
    env_file:
      - app.env
    environment:
      DATABASE_URL_FILE: /run/secrets/db_url
    secrets:
      - db_url
    healthcheck:
      <<: *healthcheck-http
      test: ["CMD", "wget", "-qO-", "http://localhost:3000/health"]
    depends_on:
      db:
        condition: service_healthy
        restart: true            # db reiniciado pelo Compose => app reinicia junto
    develop:
      watch:
        - action: sync+restart
          path: ../../app/src
          target: /app/src
        - action: rebuild
          path: ../../app/package.json

  adminer:
    <<: *restart
    image: adminer:5
    profiles: [tools]            # opcional
    ports:
      - "${ADMINER_PORT:-8081}:8080"
    depends_on:
      - db
```

E o [`db.yaml`](../exemplos/10-compose-avancado/db.yaml), incluído:

```yaml
services:
  db:
    image: postgres:17-alpine
    environment:
      POSTGRES_USER: app
      POSTGRES_DB: app
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password   # variante _FILE da imagem oficial
    secrets:
      - db_password
    # ...volume e healthcheck como no módulo 6

secrets:
  db_password:
    file: ./secrets/db_password.txt
  db_url:
    file: ./secrets/db_url.txt
```

## Prática

```bash
cd exemplos/10-compose-avancado

# Os arquivos de segredo NÃO vão para o git (veja o .gitignore da pasta)
mkdir -p secrets
printf 'senha-super-secreta' > secrets/db_password.txt
printf 'postgres://app:senha-super-secreta@db:5432/app' > secrets/db_url.txt

# Variáveis de interpolação
cp .env.example .env
```

### Ver o resultado final antes de subir

`docker compose config` é a ferramenta mais útil deste módulo: mostra o YAML final, com merge, include, âncoras e variáveis já resolvidos.

```bash
docker compose config                 # tudo resolvido
docker compose config --services      # db, app (o adminer não aparece: está num profile)
docker compose --profile tools config --services   # db, adminer, app
```

### Subir e conferir os secrets

```bash
docker compose up -d --build --wait
curl localhost:3000                   # "app": "compose-avancado-dev", "storage": "postgres"

docker compose exec app ls -l /run/secrets/
docker compose exec app cat /run/secrets/db_url
docker compose exec app env | grep senha   # nada: o segredo não está em variável
```

Repare no `"app": "compose-avancado-dev"`.
O `app.env` define `APP_NAME=compose-avancado`, mas o `compose.override.yaml` define `environment.APP_NAME`, e `environment` tem precedência sobre `env_file`.

### Profiles

```bash
docker compose --profile tools up -d --wait
# abra http://localhost:8081 (servidor: db, usuário: app, senha: senha-super-secreta, base: app)
docker compose --profile tools ps
```

Também dá para ativar por variável: `COMPOSE_PROFILES=tools docker compose up -d`.

### depends_on com restart

```bash
docker compose restart db
docker compose ps                     # a app também foi reiniciada
```

### Compose watch

```bash
docker compose watch
```

Em outro terminal, edite a mensagem em `app/src/server.js` e salve.
O Compose copia o arquivo para o container e reinicia o processo:

```text
Syncing service "app" after 2 changes were detected
service(s) ["app"] restarted
```

`curl localhost:3000` já mostra a mensagem nova.
Se você alterar o `package.json`, a ação `rebuild` gera uma imagem nova.
Desfaça a edição e saia com `Ctrl+C`.

As ações disponíveis:

| Ação | Quando usar |
|------|-------------|
| `sync` | Linguagens com hot reload próprio (Vite, Next.js dev): só copia os arquivos |
| `sync+restart` | Copia e reinicia o container (nosso caso: Node sem `--watch`) |
| `restart` | Só reinicia (ex.: arquivo de configuração montado) |
| `rebuild` | Rebuilda a imagem e recria o container (dependências mudaram) |

### Vários arquivos: dev vs produção

```bash
# Com -f explícito, o compose.override.yaml NÃO é carregado
docker compose -f compose.yaml -f compose.prod.yaml config
```

O [`compose.prod.yaml`](../exemplos/10-compose-avancado/compose.prod.yaml) troca o `build` pela imagem do registry, apaga o `develop` com `!reset` e adiciona limites de recursos:

```yaml
services:
  app:
    image: ghcr.io/tgmarinho/learn-docker:latest
    build: !reset null        # remove o campo herdado do arquivo base
    develop: !reset null
    environment:
      APP_NAME: compose-avancado-prod
    restart: always
    deploy:
      resources:
        limits:
          cpus: "0.50"
          memory: 256M
```

Regras de merge que vale decorar:

- Campos simples (`image`, `command`, `restart`) são **substituídos**.
- Mapas (`environment`, `labels`) são **mesclados** chave a chave.
- Listas como `ports` e `volumes` são **combinadas**.
- `!reset` apaga o valor herdado e `!override` substitui uma lista ou mapa inteiro.

### extends

```bash
docker compose -f extends-exemplo.yaml config
```

O serviço `worker` herda imagem, secrets, `env_file` e `depends_on` da `app`, mas troca o `command` e remove as portas.

### Limpeza

```bash
docker compose --profile tools down -v
```

## .env vs env_file vs environment

| | `.env` (na pasta do compose) | `env_file:` | `environment:` |
|---|---|---|---|
| Para quem | O **Compose**, ao ler o YAML | O **container** | O **container** |
| Uso | `${APP_PORT}`, `${APP_VERSION}` | Muitas variáveis de uma vez | Poucas variáveis, explícitas |
| Precedência no container | Não entra no container sozinho | Menor | Maior |

Ordem de precedência na interpolação: variável do shell > `.env` > valor padrão do `${VAR:-padrão}`.

## Exercício

1. Crie um `compose.test.yaml` que sobrescreve o `command` da app para `node -e "console.log('testes ok')"` e rode `docker compose -f compose.yaml -f compose.test.yaml run --rm app`.
2. Mude `APP_PORT` só no shell (`APP_PORT=3333 docker compose config | grep published`) e confirme que o shell vence o `.env`.
3. Adicione um serviço `mailpit` (imagem `axllent/mailpit`, porta `8025`) no profile `tools`.
4. Remova o `restart: true` do `depends_on`, reinicie o `db` e compare o comportamento da app.

## Erros comuns

- Colocar segredo no `environment` e vê-lo aparecer no `docker inspect`.
  Use `secrets`.
- Esperar que o `.env` chegue ao container.
  Ele só interpola o YAML; para o container, use `env_file` ou `environment`.
- Criar um `compose.override.yaml` e esquecer que ele existe: o ambiente de todo mundo muda sem ninguém ver.
  Confira sempre com `docker compose config`.
- Passar `-f compose.yaml` e estranhar que o override não foi aplicado.
- Commitar a pasta `secrets/`.

⬅️ Anterior: [9. Volumes e networks](../basico/09-volumes-e-networks.md) · ➡️ Próximo: [11. BuildKit avançado](11-buildkit-avancado.md)
