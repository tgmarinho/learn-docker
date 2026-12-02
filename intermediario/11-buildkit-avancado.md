# 11. BuildKit avançado

O BuildKit é o motor de build do Docker.
Ele faz bem mais do que executar o Dockerfile linha a linha: tem cache persistente entre builds, segredos que não vazam, estágios em paralelo, validação do Dockerfile e builds para várias arquiteturas.

Os arquivos deste módulo estão em [`exemplos/11-buildkit/`](../exemplos/11-buildkit/).
O `app/Dockerfile` do curso continua simples; aqui usamos um Dockerfile avançado com o **mesmo** código da app.

## Definições

**Cache mount** (`RUN --mount=type=cache`): uma pasta que persiste entre builds, fora das camadas da imagem.
Perfeita para o cache do npm, pip, Maven ou Go: mesmo quando a camada é refeita, os pacotes já baixados são reaproveitados.

**Secret mount** (`RUN --mount=type=secret`): disponibiliza um segredo (token, `.npmrc`, chave) **só durante aquele `RUN`**.
Ele não vai para nenhuma camada, nem para o `docker history`.

**Target** (`--target`): constrói só até um estágio específico.
Com isso, um único Dockerfile gera a imagem de dev, roda os testes e gera a imagem de produção.

**Build context nomeado** (`--build-context nome=caminho`): um contexto extra, além do principal, usado com `COPY --from=nome`.

**Escopo de ARG**: um `ARG` declarado antes do primeiro `FROM` só vale nas linhas `FROM`.
Para usar dentro de um estágio, declare de novo (`ARG NOME`, sem valor) dentro dele.

**Build checks** (`docker build --check`): um linter oficial que valida o Dockerfile sem buildar.

**Bake** (`docker buildx bake`): descreve vários builds em um arquivo HCL, como um "Compose para builds".

**Builder**: a instância do BuildKit que executa o build.
O padrão (`docker` driver) usa o daemon local.
O driver `docker-container` roda o BuildKit num container e libera recursos extras, como exportar cache e gerar imagens multi-plataforma num arquivo.

## O Dockerfile avançado

[`exemplos/11-buildkit/Dockerfile`](../exemplos/11-buildkit/Dockerfile), com os pontos principais:

```dockerfile
# syntax=docker/dockerfile:1
ARG NODE_MAJOR=24                          # global: só vale nos FROM

FROM node:${NODE_MAJOR}-alpine AS base
WORKDIR /app
COPY package.json package-lock.json ./

FROM base AS deps-dev
RUN --mount=type=cache,target=/root/.npm \
    npm ci --no-audit --no-fund

FROM base AS deps-prod
RUN --mount=type=cache,target=/root/.npm \
    --mount=type=secret,id=npmrc,target=/root/.npmrc \
    npm ci --omit=dev --no-audit --no-fund

FROM deps-dev AS dev
ENV NODE_ENV=development
COPY src ./src
CMD ["node", "--watch", "src/server.js"]

FROM deps-dev AS test
COPY src ./src
COPY --from=tests . ./tests                # contexto nomeado "tests"
RUN node --test "tests/**/*.test.js"       # teste falhou = build falhou

FROM node:${NODE_MAJOR}-alpine AS prod
ARG NODE_MAJOR                             # redeclarado para usar no LABEL
ARG APP_VERSION=dev
ENV NODE_ENV=production APP_VERSION=${APP_VERSION}
LABEL org.opencontainers.image.version=${APP_VERSION} \
      org.opencontainers.image.base.name=node:${NODE_MAJOR}-alpine
# ...copia node_modules do deps-prod, usuário node, healthcheck, CMD
```

O grafo de estágios fica assim:

```text
base ──┬── deps-dev ──┬── dev
       │              └── test
       └── deps-prod ──────── prod
```

O BuildKit só executa os estágios necessários para o target pedido, e executa em paralelo os que não dependem um do outro.
Buildar `--target prod` nunca roda `dev` nem `test`.

## Prática

Todos os comandos rodam de dentro de `exemplos/11-buildkit`, com o contexto principal apontando para a app:

```bash
cd exemplos/11-buildkit
```

### Um Dockerfile, três imagens

```bash
# Testes: precisa do contexto nomeado "tests"
docker build -f Dockerfile --build-context tests=./tests --target test --progress=plain ../../app
```

Saída esperada, no meio do log:

```text
✔ GET /health responde 200
✔ FAIL_HEALTHCHECK=true faz o /health responder 500
ℹ tests 2
ℹ pass 2
ℹ fail 0
```

Se um teste falhar, o build termina com erro, e o CI não publica nada.

```bash
# Imagem de dev, com node --watch
docker build -f Dockerfile --target dev -t learn-docker:dev ../../app

# Imagem de produção, com versão
docker build -f Dockerfile --target prod --build-arg APP_VERSION=2.0.0 -t learn-docker:2.0.0 ../../app
docker image inspect learn-docker:2.0.0 --format '{{json .Config.Labels}}'
```

### Escopo de ARG

```bash
docker build --no-cache --progress=plain -f Dockerfile.arg-escopo . 2>&1 | grep 'redeclarar: \['
```

```text
sem redeclarar: []
depois de redeclarar: [24]
```

> Cuidado com nomes de ARG que colidem com `ENV` da imagem base.
> A imagem `node` já define `ENV NODE_VERSION=24.x.y`: um `ARG NODE_VERSION` "funcionaria" dentro do estágio por acidente, mostrando o valor da imagem e não o seu.
> Por isso o exemplo usa `NODE_MAJOR`.

### Segredos no build: o jeito errado e o certo

O jeito **errado** é passar o token como `ARG`:

```dockerfile
FROM alpine
ARG NPM_TOKEN
RUN echo "usando o token" > /dev/null
```

```bash
docker build --build-arg NPM_TOKEN=meu-token-secreto-123 -t vaza .
docker history --no-trunc vaza | grep NPM_TOKEN   # NPM_TOKEN=meu-token-secreto-123
```

Qualquer pessoa com acesso à imagem lê o token.

O jeito **certo** é o secret mount.
Para um registry npm privado, o `.npmrc` com o token vira um secret:

```bash
echo "//registry.npmjs.org/:_authToken=meu-token-secreto-123" > npmrc   # está no .gitignore

docker build -f Dockerfile --target prod --secret id=npmrc,src=./npmrc -t learn-docker:secret ../../app

docker history --no-trunc learn-docker:secret | grep -c meu-token-secreto   # 0
docker run --rm --user root learn-docker:secret ls /root/.npmrc             # No such file or directory
rm npmrc
```

O arquivo existiu só durante o `npm ci` do estágio `deps-prod`.
Também dá para passar o segredo a partir de uma variável de ambiente: `--secret id=npmrc,env=NPMRC_CONTENT`.

### Cache mount

O `--mount=type=cache,target=/root/.npm` guarda os pacotes baixados entre builds, mesmo com `--no-cache` (que invalida as camadas, mas não os cache mounts).
Na nossa app, com uma única dependência, a diferença de tempo é imperceptível.
Em projetos com centenas de pacotes, mudar uma dependência deixa de significar baixar tudo de novo, e o ganho chega a minutos.

```bash
docker build --no-cache -f Dockerfile --target deps-prod ../../app
```

### Build checks

```bash
docker build --check -f Dockerfile.ruim .
```

```text
Check complete, 5 warnings have been found!
WARNING: FromAsCasing
WARNING: SecretsUsedInArgOrEnv     (ARG NPM_TOKEN)
WARNING: SecretsUsedInArgOrEnv     (ENV API_KEY)
WARNING: WorkdirRelativePath
WARNING: JSONArgsRecommended
```

O Dockerfile avançado passa limpo:

```bash
docker build --check -f Dockerfile --build-context tests=./tests ../../app
# Check complete, no warnings found.
```

Coloque `docker build --check` no CI.
Para transformar avisos em erro, adicione no topo do Dockerfile: `# check=error=true`.

### Bake: todos os builds em um arquivo

O [`docker-bake.hcl`](../exemplos/11-buildkit/docker-bake.hcl) declara os alvos `dev`, `test` e `prod`, herdando de um alvo base:

```hcl
variable "VERSION" { default = "dev" }

group "default" { targets = ["test", "prod"] }

target "_base" {
  context    = "app"
  dockerfile = "../exemplos/11-buildkit/Dockerfile"
  contexts   = { tests = "exemplos/11-buildkit/tests" }
}

target "prod" {
  inherits = ["_base"]
  target   = "prod"
  args     = { APP_VERSION = VERSION }
  tags     = ["learn-docker:${VERSION}", "learn-docker:latest"]
}
```

Rode da **raiz do repositório**:

```bash
cd ../..
docker buildx bake -f exemplos/11-buildkit/docker-bake.hcl --print prod   # configuração resolvida
VERSION=1.2.0 docker buildx bake -f exemplos/11-buildkit/docker-bake.hcl  # roda test e prod
docker run --rm -p 8080:3000 learn-docker:1.2.0                           # "version": "1.2.0"
```

> O bake pede permissão explícita para ler arquivos fora da pasta atual (`--allow=fs.read=...`).
> Rodar da raiz, com caminhos relativos a ela, evita isso.

### Exportar e importar cache

No CI, cada job começa com uma máquina limpa e sem cache.
A solução é exportar o cache do BuildKit para algum lugar e importar no próximo build.
Isso exige um builder com o driver `docker-container`:

```bash
cd exemplos/11-buildkit
docker buildx create --name meu-builder --driver docker-container

# Build 1: exporta o cache para uma pasta
docker buildx build --builder meu-builder -f Dockerfile --target prod \
  --cache-to type=local,dest=./cache,mode=max ../../app

# Simula uma máquina nova: apaga o builder e cria outro
docker buildx rm meu-builder
docker buildx create --name meu-builder --driver docker-container

# Build 2: importa o cache, e os passos aparecem como CACHED
docker buildx build --builder meu-builder -f Dockerfile --target prod \
  --cache-from type=local,src=./cache ../../app
```

Os destinos de cache mais usados:

| Tipo | Exemplo | Quando usar |
|------|---------|-------------|
| `local` | `type=local,dest=./cache` | Testes e CI com cache em disco |
| `registry` | `type=registry,ref=ghcr.io/eu/app:buildcache,mode=max` | Compartilhar cache entre máquinas e CIs diferentes |
| `gha` | `type=gha,mode=max` | GitHub Actions (é o que o workflow deste repo usa) |
| `inline` | `type=inline` | Cache embutido na própria imagem (só `mode=min`) |

`mode=max` exporta o cache de **todos** os estágios, inclusive os intermediários.
`mode=min` (padrão) exporta só as camadas da imagem final.

### Multi-plataforma

```bash
docker buildx build --builder meu-builder -f Dockerfile --target prod \
  --platform linux/amd64,linux/arm64 \
  --output type=oci,dest=learn-docker-multi.tar ../../app

docker buildx rm meu-builder
```

O resultado é um índice OCI com uma imagem para `amd64` e outra para `arm64`.
Na prática, você usa `--push` para mandar direto ao registry, como o workflow do GitHub Actions faz.
O builder padrão só consegue fazer `--load` de imagens multi-plataforma se o Docker Desktop estiver usando o containerd image store (Settings > General).

## Exercício

1. Quebre um teste em `tests/health.test.js` (troque `200` por `201`), rode o target `test` e veja o build falhar.
   Desfaça.
2. Adicione um target `lint` no Dockerfile que roda `node --check src/server.js` e inclua no grupo `default` do bake.
3. Rode `docker build --check` no `app/Dockerfile` do curso.
4. Passe o secret pela variável de ambiente (`--secret id=npmrc,env=NPMRC`) em vez de arquivo.

## Erros comuns

- Passar tokens por `ARG` ou `ENV`: ficam gravados no histórico da imagem.
- Esquecer o `# syntax=docker/dockerfile:1` e usar recursos novos num frontend antigo.
- Usar um `ARG` global dentro de um estágio sem redeclarar e receber string vazia.
- `pull access denied ... library/tests`: você esqueceu o `--build-context tests=...`, e o BuildKit tentou baixar uma imagem chamada `tests`.
  Vale também para o `--check`.
- `No output specified with docker-container driver`: com esse driver, a imagem só fica no cache.
  Use `--load`, `--push` ou `--output`.
- Esperar que `--no-cache` limpe os cache mounts.
  Para isso, use `docker builder prune`.

⬅️ Anterior: [10. Compose avançado](10-compose-avancado.md) · ➡️ Próximo: [12. Imagens mínimas](12-imagens-minimas.md)
