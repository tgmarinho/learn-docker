# 🐳 Curso de Docker: do básico ao avançado

Um curso direto ao ponto, com definições curtas e prática de verdade.
Cada módulo tem conceitos, comandos para rodar, um exercício e os erros mais comuns.
Todo o curso usa a mesma app de exemplo (um contador de visitas em Node.js + Postgres), que evolui do primeiro `docker run` até um cluster Swarm com rolling update e rollback automático.
Todos os comandos de prática foram executados e validados antes de entrar no curso.

## Os três níveis

| Nível | Para quem | Ao terminar, você consegue |
|-------|-----------|----------------------------|
| 🟢 [Básico](#-básico) | Nunca usou Docker ou usa copiando comandos | Containerizar uma app, rodar com banco via Compose e publicar em produção |
| 🟡 [Intermediário](#-intermediário) | Já usa Docker no dia a dia | Montar ambientes de dev produtivos, imagens pequenas e seguras e investigar qualquer problema |
| 🔴 [Avançado](#-avançado) | Quer dominar a ferramenta e operar em produção | Entender o Docker por dentro, proteger a cadeia de suprimentos, fazer deploy sem downtime e orquestrar com Swarm |

## 🟢 Básico

| # | Módulo | Você vai aprender |
|---|--------|-------------------|
| 1 | [Por que Docker](basico/01-por-que-docker.md) | O problema que o Docker resolve, imagem vs container, container vs VM |
| 2 | [Dockerfile](basico/02-dockerfile.md) | Instruções, camadas, cache, multi-stage e boas práticas |
| 3 | [Build e listar imagens](basico/03-build-e-imagens.md) | `docker build`, tags, `docker images`, `history`, limpeza |
| 4 | [Rodar com port forward](basico/04-run-e-port-forward.md) | `docker run`, `-p`, `-d`, `-e`, logs, ciclo de vida |
| 5 | [Entrar no container](basico/05-entrar-no-container.md) | `docker exec`, `inspect`, `cp`, debug |
| 6 | [Docker Compose](basico/06-docker-compose.md) | Vários serviços com um arquivo, `depends_on`, healthcheck |
| 7 | [Registry](basico/07-registry.md) | Docker Hub, GHCR, registry local, tag e push |
| 8 | [Deploy](basico/08-deploy.md) | CI que publica a imagem, deploy em VPS e em PaaS |
| 9 | [Volumes e networks](basico/09-volumes-e-networks.md) | Persistência de dados e comunicação entre containers |

## 🟡 Intermediário

| # | Módulo | Você vai aprender |
|---|--------|-------------------|
| 10 | [Compose avançado](intermediario/10-compose-avancado.md) | Merge de arquivos e override, profiles, `watch`, `.env` vs `env_file`, secrets, `include`/`extends`, âncoras `x-` |
| 11 | [BuildKit avançado](intermediario/11-buildkit-avancado.md) | Cache e secret mounts, targets dev/test/prod, escopo de ARG, `--check`, `bake`, export de cache, multi-plataforma |
| 12 | [Imagens mínimas](intermediario/12-imagens-minimas.md) | Debian vs alpine vs distroless vs scratch com números reais, debug sem shell, `dive` |
| 13 | [Segurança em runtime](intermediario/13-seguranca-em-runtime.md) | Usuário não-root, `read_only`, capabilities, `no-new-privileges`, limites de memória/CPU/processos e os perigos de `docker.sock` e `--privileged` |
| 14 | [Logs e observabilidade](intermediario/14-logs-e-observabilidade.md) | Log drivers, rotação, logs estruturados em JSON, `docker events`, `stats`, histórico de health check e painel de logs com Dozzle |
| 15 | [Debug avançado](intermediario/15-debug-avancado.md) | Exit codes, OOMKilled, PID 1 e sinais, `docker debug`, sidecar netshoot, `docker diff`, crash loops e debug de build |

## 🔴 Avançado

| # | Módulo | Você vai aprender |
|---|--------|-------------------|
| 16 | [Por dentro do Docker](avancado/16-por-dentro-do-docker.md) | dockerd, containerd, shim e runc, padrão OCI, namespaces, cgroups v2, overlay2 e um container montado na mão |
| 17 | [Supply chain](avancado/17-supply-chain.md) | Scan com Trivy, SBOM, provenance SLSA, assinatura com cosign e pipeline de CI seguro |
| 18 | [Rootless, seccomp e AppArmor](avancado/18-rootless-seccomp-apparmor.md) | Perfis seccomp, perigos do `--privileged`, user namespaces, Docker rootless e AppArmor |
| 19 | [Redes a fundo](avancado/19-redes-a-fundo.md) | Drivers, veth/bridge/DNAT por dentro, DNS 127.0.0.11, aliases, redes `internal`, tcpdump com netshoot, IPv6 e address pools |
| 20 | [Deploy sem downtime](avancado/20-deploy-sem-downtime.md) | Recreate, rolling, blue-green e canary; proxy com health check ativo, graceful shutdown, expand/contract e rollback, com lab provando zero erros |
| 21 | [Swarm: conceitos e cluster local](avancado/21-swarm-conceitos-e-cluster.md) | Managers, workers, Raft e quórum, quando usar Swarm vs Kubernetes, cluster de 3 nós com Docker-in-Docker |
| 22 | [Swarm: services e routing mesh](avancado/22-swarm-services-e-routing-mesh.md) | `docker service`, réplicas, modo global, routing mesh, autocura, constraints e drain |
| 23 | [Swarm: stacks, secrets e configs](avancado/23-swarm-stacks-secrets-configs.md) | `docker stack deploy`, rede overlay, registry interno, secrets como arquivo, configs, banco fixado num nó |
| 24 | [Swarm: rolling update, rollback e HA](avancado/24-swarm-rolling-update-e-ha.md) | `update_config`, rolling update sem downtime, rollback automático por healthcheck, falha de nó e perda de quórum |
| 25 | [Swarm em produção](avancado/25-swarm-em-producao.md) | Portas e firewall, managers drenados, rotação de tokens e CA, autolock, backup do Raft, Traefik com labels, checklist |
| 26 | [Ponte para Kubernetes](avancado/26-ponte-para-kubernetes.md) | Equivalências Swarm para Kubernetes, manifests da app, k3s em container, rolling update e `rollout undo` |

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
├── basico/                   # Módulos 1 a 9
├── intermediario/            # Módulos 10 a 15
├── avancado/                 # Módulos 16 a 26 (inclui Docker Swarm e ponte para Kubernetes)
├── exemplos/                 # Arquivos de apoio dos módulos intermediários e avançados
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
   Os do básico levam de 10 a 20 minutos cada; os do intermediário e do avançado, de 20 a 40.
   Se você já domina um nível, pule direto para o próximo.
3. Rode todos os comandos.
   Docker se aprende com as mãos no terminal.
4. Faça o exercício no fim de cada módulo antes de avançar.

## A app de exemplo

| Rota | O que faz |
|------|-----------|
| `GET /` | Registra uma visita e retorna o total, o hostname do container e onde está guardando (`memory` ou `postgres`) |
| `GET /health` | Health check usado pelo Docker, pelo Compose e pelo Swarm |

| Variável | Efeito |
|----------|--------|
| `DATABASE_URL` | Conexão com o Postgres. Sem ela, as visitas ficam em memória |
| `DATABASE_URL_FILE` | Lê a conexão de um arquivo, para usar com secrets |
| `APP_VERSION` | Versão exibida na resposta, definida no build com `--build-arg` |
| `FAIL_HEALTHCHECK` | Com `true`, o `/health` responde 500 e simula uma release quebrada |
| `PORT` / `APP_NAME` | Porta HTTP (padrão 3000) e nome exibido |

A diferença entre guardar em memória e no Postgres é o fio condutor para entender volumes, networks e Compose.
Versão e health check quebrado são a base das práticas de deploy sem downtime e rollback.

## Licença

MIT
