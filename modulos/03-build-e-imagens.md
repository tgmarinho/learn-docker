# 3. Build e listar imagens

## Definições

**Build**: o processo de ler o Dockerfile e gerar uma imagem.
Quem faz o build hoje é o **BuildKit**, o builder padrão do Docker.

**Contexto de build**: a pasta (normalmente `.`) enviada ao builder.
O `COPY` só enxerga arquivos dentro do contexto.

**Tag**: um nome legível para a imagem no formato `[registry/]repositório:tag`.
Exemplos: `learn-docker:1.0`, `ghcr.io/tgmarinho/learn-docker:latest`.
Sem tag explícita, o Docker usa `latest`.

**Image ID / digest**: identificadores únicos (hash) do conteúdo da imagem.
A tag pode mudar de dono, o digest não.

## Prática

Entre na pasta da app:

```bash
cd app
```

### Buildar

```bash
# -t define o nome:tag e o ponto final é o contexto de build
docker build -t learn-docker:1.0 .
```

### Listar imagens

```bash
docker images                     # todas
docker images learn-docker        # filtra pelo repositório
docker image ls --format '{{.Repository}}:{{.Tag}}  {{.Size}}'
```

### Mais de uma tag para a mesma imagem

```bash
docker tag learn-docker:1.0 learn-docker:latest
docker images learn-docker        # mesmo IMAGE ID, duas tags
```

### Inspecionar camadas e metadados

```bash
docker history learn-docker:1.0   # camadas e o tamanho de cada uma
docker image inspect learn-docker:1.0 --format '{{.Config.User}} {{.Config.Cmd}} {{.Config.ExposedPorts}}'
```

### Ver o cache funcionando

```bash
# Rode o build de novo sem mudar nada: todos os passos aparecem como CACHED
docker build -t learn-docker:1.0 .

# Mude o código e builde de novo
echo "// mudança" >> src/server.js
docker build -t learn-docker:1.1 .
# Repare: o "npm ci" continua CACHED, só o "COPY src" e seguintes são refeitos
git checkout src/server.js
```

### Opções úteis de build

```bash
docker build --no-cache -t learn-docker:1.0 .      # ignora o cache
docker build --progress=plain -t learn-docker:1.0 . # log completo de cada passo
docker build -f Dockerfile -t learn-docker:1.0 .    # Dockerfile com outro nome/caminho
docker build --platform linux/amd64 -t learn-docker:amd64 .  # outra arquitetura
```

### Limpeza

```bash
docker rmi learn-docker:1.1        # remove uma tag/imagem
docker image prune                 # remove imagens "dangling" (<none>:<none>)
docker system df                   # quanto espaço o Docker está usando
docker builder prune               # limpa o cache de build
```

## Exercício

1. Builde a app como `learn-docker:1.0` e anote o tamanho.
2. Troque `node:24-alpine` por `node:24` nos dois `FROM`, builde como `learn-docker:debian` e compare os tamanhos com `docker images learn-docker`.
   Depois desfaça a mudança.
3. Use `docker history` para descobrir qual camada é a maior.
4. Faça uma mudança só no `src/server.js` e confirme que o `npm ci` veio do cache.

## Erros comuns

- Esquecer o `.` no final do `docker build`.
- `COPY failed: file not found`: o arquivo está fora do contexto de build ou está no `.dockerignore`.
- Acumular imagens `<none>` depois de muitos builds.
  Use `docker image prune` de vez em quando.

⬅️ Anterior: [2. Dockerfile](02-dockerfile.md) · ➡️ Próximo: [4. Rodar com port forward](04-run-e-port-forward.md)
