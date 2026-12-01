# 7. Registry

## Definições

**Registry**: servidor que armazena e distribui imagens.
**Repositório**: um conjunto de imagens com o mesmo nome e tags diferentes (ex.: `tgmarinho/learn-docker` com as tags `1.0`, `1.1`, `latest`).

Registries mais usados:

| Registry | Prefixo da imagem | Observação |
|----------|-------------------|------------|
| Docker Hub | `usuario/imagem` (ou só `imagem` para oficiais) | Padrão do Docker |
| GitHub Container Registry (GHCR) | `ghcr.io/usuario/imagem` | Integrado ao GitHub e ao GitHub Actions |
| AWS ECR, Google Artifact Registry, Azure ACR | URL da conta na nuvem | Usados com os serviços de cada nuvem |
| Registry próprio | `meu-servidor:porta/imagem` | Imagem oficial `registry` |

O **nome completo** de uma imagem diz onde ela mora:

```text
ghcr.io / tgmarinho / learn-docker : 1.0
   │          │            │          └── tag
   │          │            └── repositório
   │          └── namespace (usuário/organização)
   └── registry (omitido = Docker Hub)
```

`docker pull node:24-alpine` é, na verdade, `docker pull docker.io/library/node:24-alpine`.

## Fluxo

1. `docker login` no registry.
2. `docker tag` para dar à imagem o nome completo do registry.
3. `docker push` para enviar.
4. Em outra máquina, `docker pull` (ou `docker run`, que faz o pull sozinho).

## Prática 1: registry local (sem conta nenhuma)

```bash
# Sobe um registry na porta 5050 (a 5000 costuma estar ocupada pelo AirPlay no macOS)
docker run -d --name registry -p 5050:5000 registry:2

# Dá o nome completo e envia
docker tag learn-docker:1.0 localhost:5050/learn-docker:1.0
docker push localhost:5050/learn-docker:1.0

# A API do registry
curl localhost:5050/v2/_catalog
curl localhost:5050/v2/learn-docker/tags/list

# Apaga a cópia local e baixa do registry
docker rmi localhost:5050/learn-docker:1.0
docker pull localhost:5050/learn-docker:1.0

docker rm -f registry
```

## Prática 2: Docker Hub

```bash
docker login                       # usuário e access token (hub.docker.com > Account settings > Personal access tokens)
docker tag learn-docker:1.0 SEU_USUARIO/learn-docker:1.0
docker tag learn-docker:1.0 SEU_USUARIO/learn-docker:latest
docker push SEU_USUARIO/learn-docker:1.0
docker push SEU_USUARIO/learn-docker:latest
```

## Prática 3: GitHub Container Registry (GHCR)

Crie um Personal Access Token (classic) com o escopo `write:packages`, ou use o `gh`:

```bash
# Opção A: com o GitHub CLI (precisa do escopo write:packages)
gh auth refresh -s write:packages
gh auth token | docker login ghcr.io -u SEU_USUARIO --password-stdin

# Opção B: com um token
echo "$GITHUB_TOKEN" | docker login ghcr.io -u SEU_USUARIO --password-stdin

docker tag learn-docker:1.0 ghcr.io/SEU_USUARIO/learn-docker:1.0
docker push ghcr.io/SEU_USUARIO/learn-docker:1.0
```

O pacote aparece em `github.com/SEU_USUARIO?tab=packages`.
Publicado manualmente assim, ele nasce privado.
Para deixar público: página do pacote > Package settings > Change visibility.
Já um pacote publicado pelo GitHub Actions de um repositório fica vinculado a ele e herda a sua visibilidade.

> Neste repo, quem publica no GHCR é o GitHub Actions automaticamente.
> Veja o próximo módulo.

## Imagens multi-arquitetura

Macs com Apple Silicon geram imagens `arm64`.
A maioria dos servidores é `amd64`.
Para publicar uma imagem que funciona nos dois:

```bash
docker buildx build --platform linux/amd64,linux/arm64 \
  -t ghcr.io/SEU_USUARIO/learn-docker:1.0 --push .
```

## Estratégia de tags

- **Versão semântica** (`1.0.0`, `1.0`, `1`): o que você usa em produção.
- **SHA do commit** (`sha-a1b2c3d`): rastreia exatamente qual código está rodando.
- **`latest`**: conveniente, mas ambíguo.
  Evite depender dele em produção.
- Nunca reaproveite uma tag de versão para outro conteúdo.

## Exercício

1. Faça o fluxo completo no registry local.
2. Publique a imagem no Docker Hub **ou** no GHCR com as tags `1.0` e `latest`.
3. Apague a imagem local (`docker rmi`) e rode direto do registry com `docker run -p 8080:3000 ...`.

## Erros comuns

- `denied: requested access to the resource is denied`: não fez login, ou o nome da imagem não começa com o seu usuário/registry.
- `exec format error` ao rodar no servidor: a imagem foi buildada para outra arquitetura (arm64 no Mac, amd64 no servidor).
  Use `--platform` ou build multi-arquitetura.
- Publicar imagem com segredo dentro (um `.env` copiado por engano).
  Imagens públicas são baixadas e inspecionadas por qualquer pessoa.

⬅️ Anterior: [6. Docker Compose](06-docker-compose.md) · ➡️ Próximo: [8. Deploy](08-deploy.md)
