# 23. Swarm: stacks, secrets e configs

## Definições

**Stack**: um conjunto de services, redes, volumes, secrets e configs descritos num arquivo no formato do Compose e implantados com `docker stack deploy`.
Rodar o deploy de novo com o arquivo alterado **atualiza** só o que mudou.

**Seção `deploy:`**: a parte do arquivo que só o Swarm usa: réplicas, recursos, restart policy, update e rollback, placement.
O `docker compose up` ignora quase tudo dela.

**Rede overlay**: uma rede que atravessa todos os nós do cluster.
Containers em máquinas diferentes conversam como se estivessem na mesma rede, inclusive pelo nome do service (`db`).

**Secret**: um dado sensível (senha, token, chave) guardado **criptografado** no Raft e entregue só aos containers que o declaram, como um arquivo em memória em `/run/secrets/<nome>`.
Nunca aparece no `docker inspect`, em variáveis de ambiente ou na imagem.

**Config**: igual a um secret, mas para dados não sensíveis (arquivos de configuração, scripts de inicialização).
Não é criptografado e pode ser montado em qualquer caminho.

**Por que arquivo e não variável de ambiente?**
Variáveis vazam com facilidade: aparecem no `docker inspect`, em logs de erro, em dumps de processo e são herdadas por processos filhos.
Por isso, imagens oficiais aceitam variáveis com sufixo `_FILE` (`POSTGRES_PASSWORD_FILE`) e a app do curso aceita `DATABASE_URL_FILE`.

## Diferenças em relação ao Compose

| Compose (`docker compose up`) | Swarm (`docker stack deploy`) |
|---|---|
| `build:` funciona | `build:` é ignorado: a imagem precisa estar num registry |
| `depends_on` controla a ordem | `depends_on` é ignorado: a app precisa tentar de novo até o banco subir |
| Redes `bridge` | Redes `overlay` |
| Secrets a partir de arquivos locais | Secrets guardados no cluster (`docker secret create`) |
| `container_name`, `restart:` | Ignorados: use `deploy.restart_policy` |

## O arquivo da stack

Abra [`exemplos/swarm/stack.yaml`](../exemplos/swarm/stack.yaml).
Os pontos principais:

```yaml
services:
  app:
    image: ${APP_IMAGE:-ghcr.io/tgmarinho/learn-docker:latest}
    ports:
      - "8080:3000"
    environment:
      DATABASE_URL_FILE: /run/secrets/database_url   # a app lê a conexão do secret
    secrets:
      - database_url
    healthcheck:
      start_period: 60s        # tempo para conectar no banco antes das falhas contarem
    deploy:
      replicas: 3
      resources:
        limits: { cpus: "0.50", memory: 128M }
      restart_policy:
        condition: any         # serviço de longa duração: sempre recriar
      update_config:           # detalhado no módulo 24
        order: start-first
        failure_action: rollback

  db:
    image: postgres:17-alpine
    environment:
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password
    secrets:
      - db_password
    configs:
      - source: db_init
        target: /docker-entrypoint-initdb.d/01-init.sql
    volumes:
      - db-data:/var/lib/postgresql/data
    deploy:
      placement:
        constraints:
          - node.labels.db == true   # o volume é local: fixe o banco num nó

secrets:
  db_password: { external: true }    # criados antes com docker secret create
  database_url: { external: true }

configs:
  db_init:
    file: ./init.sql                 # lido do disco no momento do deploy

networks:
  backend:
    driver: overlay
```

Repare no volume do Postgres: um volume nomeado existe **só no nó** onde foi criado.
Se o banco fosse reagendado em outro nó, ele subiria com um volume vazio.
Por isso a constraint fixa o banco no nó com o label `db=true`.
Em produção, a alternativa é usar um banco gerenciado ou um driver de volume compartilhado.

## Prática

### 1. Um registry dentro do cluster

O Swarm não builda imagens: cada nó precisa baixá-las de um registry.
Para não depender de uma conta externa, suba um registry como service do próprio cluster:

```bash
sw service create --name registry --publish 5000:5000 registry:2
```

Graças ao routing mesh, **todos** os nós enxergam o registry em `127.0.0.1:5000`.
E o Docker aceita registries em `127.0.0.1` sem HTTPS.

Agora builde a app **dentro do manager** (o repositório está montado em `/lab`) e publique:

```bash
docker exec swarm-manager docker build --build-arg APP_VERSION=1 -t 127.0.0.1:5000/learn-docker:1 /lab/app
sw push 127.0.0.1:5000/learn-docker:1

# Qualquer nó consegue ver a imagem no registry
docker exec swarm-worker2 wget -qO- http://127.0.0.1:5000/v2/learn-docker/tags/list
```

### 2. Label do nó do banco, secrets

```bash
sw node update --label-add db=true worker1

printf 'S3nh4-F0rte' | sw secret create db_password -
printf 'postgres://app:S3nh4-F0rte@db:5432/app' | sw secret create database_url -

sw secret ls
sw secret inspect database_url --format '{{.Spec.Name}} data={{.Spec.Data}}'
```

O `data=[]` mostra que nem o `inspect` revela o conteúdo de um secret.

> Use `printf` e não `echo`: o `echo` adiciona uma quebra de linha no fim, que vira parte da senha.

### 3. Deploy da stack

```bash
docker exec -i -e APP_IMAGE=127.0.0.1:5000/learn-docker:1 swarm-manager \
  docker stack deploy --detach=false -c /lab/exemplos/swarm/stack.yaml app
```

A variável `APP_IMAGE` troca a imagem sem editar o arquivo.
Sem ela, a stack usa a imagem publicada no GHCR.

```bash
sw stack ls
sw stack services app
sw stack ps app --filter desired-state=running
```

```text
NAME      REPLICAS
app_app   3/3
app_db    1/1
```

Os services ganham o prefixo da stack (`app_app`, `app_db`).
Dentro da rede da stack, eles continuam se encontrando pelo nome curto (`db`).

### 4. Testar

```bash
for i in 1 2 3 4 5 6; do curl -s localhost:8080 | grep -E 'version|hostname|visits' | tr -d '\n '; echo; done
```

```text
"version":"1","hostname":"c5bbf30ae773","visits":1
"version":"1","hostname":"90cc13c5116b","visits":2
"version":"1","hostname":"949b34e09b7e","visits":3
"version":"1","hostname":"c5bbf30ae773","visits":4
```

Agora as 3 réplicas, em nós diferentes, compartilham o mesmo contador, porque ele está no Postgres.

### 5. Onde estão o secret e o config

```bash
# Um container da app no worker2
T=$(docker exec swarm-worker2 docker ps -q --filter name=app_app | head -1)
docker exec swarm-worker2 docker exec $T sh -c 'ls -l /run/secrets; env | grep DATABASE'
```

```text
-r--r--r--    1 root     root            38 Dec  2 01:56 database_url
DATABASE_URL_FILE=/run/secrets/database_url
```

A senha não está em nenhuma variável de ambiente, só no arquivo.

```bash
# O config criou a tabela app_info na primeira inicialização do banco
D=$(docker exec swarm-worker1 docker ps -q --filter name=app_db)
docker exec swarm-worker1 docker exec $D psql -U app -tc 'select * from app_info'

sw config ls
sw config inspect app_db_init --pretty
```

### 6. Atualizar a stack

Edite o arquivo (por exemplo, `replicas: 4`) e rode o mesmo `docker stack deploy`.
Só o que mudou é atualizado.

Secrets e configs são **imutáveis**: para trocar uma senha, crie um secret novo (`db_password_v2`), aponte a stack para ele e remova o antigo depois.

### Remover a stack

Só no fim do módulo 24, porque ele continua desta stack:

```bash
sw stack rm app
# O volume do banco continua no worker1:
docker exec swarm-worker1 docker volume ls
```

## Exercício

1. Faça o deploy da stack e confirme que o contador é compartilhado entre as réplicas.
2. Mude o número de réplicas no arquivo para 5, rode o deploy de novo e veja só o service da app ser atualizado.
3. Troque o label `db=true` para o worker2 e rode o deploy.
   O que acontece com os dados do contador?
   Por quê?
4. Crie um config com um arquivo HTML qualquer e monte-o num service `nginx:alpine` em `/usr/share/nginx/html/index.html`.

## Erros comuns

- Colocar `build:` na stack e esperar que o Swarm builde.
  A imagem precisa estar num registry acessível por **todos** os nós.
- Imagem só no Docker do manager: os workers não conseguem baixá-la e as tasks ficam em `Rejected` com `No such image`.
- Confiar no `depends_on`.
  No Swarm a app precisa tentar conectar de novo até o banco ficar pronto, e o healthcheck precisa de um `start_period` que dê tempo para isso.
- `restart_policy: condition: on-failure` num serviço web.
  Se o Swarm parar uma task (por exemplo, por healthcheck falhando) e a app sair com código 0, a task termina como `Complete` e **nunca** é recriada.
  O service fica em `1/3` para sempre.
  Para serviços de longa duração, use `condition: any`.
- Banco com volume local sem constraint: ao ser reagendado em outro nó, sobe vazio.
- Senha com quebra de linha no fim por usar `echo` para criar o secret.

⬅️ Anterior: [22. Services e routing mesh](22-swarm-services-e-routing-mesh.md) · ➡️ Próximo: [24. Rolling update, rollback e alta disponibilidade](24-swarm-rolling-update-e-ha.md)
