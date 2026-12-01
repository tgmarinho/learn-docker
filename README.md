# 🐳 Curso rápido de Docker

Um curso direto ao ponto: definições curtas e prática de verdade.
Cada módulo tem conceitos, comandos para rodar, um exercício e os erros mais comuns.
Todo o curso usa a mesma app de exemplo (um contador de visitas em Node.js + Postgres), que vai evoluindo do `docker run` até o deploy.

## Roadmap

| # | Módulo | Você vai aprender |
|---|--------|-------------------|
| 1 | [Por que Docker](modulos/01-por-que-docker.md) | O problema que o Docker resolve, imagem vs container, container vs VM |
| 2 | [Dockerfile](modulos/02-dockerfile.md) | Instruções, camadas, cache, multi-stage e boas práticas |
| 3 | [Build e listar imagens](modulos/03-build-e-imagens.md) | `docker build`, tags, `docker images`, `history`, limpeza |
| 4 | [Rodar com port forward](modulos/04-run-e-port-forward.md) | `docker run`, `-p`, `-d`, `-e`, logs, ciclo de vida |
| 5 | [Entrar no container](modulos/05-entrar-no-container.md) | `docker exec`, `inspect`, `cp`, debug |
| 6 | [Docker Compose](modulos/06-docker-compose.md) | Vários serviços com um arquivo, `depends_on`, healthcheck |
| 7 | [Registry](modulos/07-registry.md) | Docker Hub, GHCR, registry local, tag e push |
| 8 | [Deploy](modulos/08-deploy.md) | CI que publica a imagem, deploy em VPS e em PaaS |
| 9 | [Volumes e networks](modulos/09-volumes-e-networks.md) | Persistência de dados e comunicação entre containers |

Extra: [Cheatsheet](CHEATSHEET.md) com os comandos do dia a dia.

## Pré-requisitos

- [Docker Desktop](https://docs.docker.com/get-started/get-docker/) (macOS/Windows) ou Docker Engine (Linux).
- Um terminal e noções básicas de linha de comando.
- Opcional: conta no GitHub (módulos 7 e 8).

Confira a instalação:

```bash
docker version
docker compose version
docker run --rm hello-world
```

## Estrutura do repositório

```text
.
├── app/                      # App de exemplo usada em todo o curso
│   ├── src/server.js         # Servidor HTTP: contador de visitas
│   ├── Dockerfile            # Multi-stage, usuário não-root, healthcheck
│   ├── .dockerignore
│   ├── compose.yaml          # Dev: app + Postgres + volume + rede
│   └── compose.prod.yaml     # Prod: usa a imagem publicada no registry
├── modulos/                  # Os 9 módulos do curso
├── .github/workflows/        # CI que builda e publica a imagem no GHCR
└── CHEATSHEET.md
```

## Como estudar

1. Clone o repo e entre na pasta da app:

   ```bash
   git clone https://github.com/tgmarinho/learn-docker.git
   cd learn-docker/app
   ```

2. Siga os módulos em ordem.
   Cada um leva de 10 a 20 minutos.
3. Rode todos os comandos.
   Docker se aprende com as mãos no terminal.
4. Faça o exercício no fim de cada módulo antes de avançar.

## A app de exemplo

| Rota | O que faz |
|------|-----------|
| `GET /` | Registra uma visita e retorna o total, o hostname do container e onde está guardando (`memory` ou `postgres`) |
| `GET /health` | Health check usado pelo Docker e pelo Compose |

Sem a variável `DATABASE_URL`, a app guarda as visitas em memória.
Com ela, guarda no Postgres.
Essa diferença é o fio condutor para entender volumes, networks e Compose.

## Licença

MIT
