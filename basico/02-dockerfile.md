# 2. Dockerfile

## Definição

O Dockerfile é um arquivo de texto com instruções executadas em ordem para construir uma imagem.
Cada instrução que altera o sistema de arquivos (`RUN`, `COPY`, `ADD`) gera uma **camada** (layer).
A imagem final é uma pilha dessas camadas.

## Instruções essenciais

| Instrução | Para que serve |
|-----------|----------------|
| `FROM` | Imagem base. Todo Dockerfile começa aqui. |
| `WORKDIR` | Define (e cria) o diretório de trabalho para as próximas instruções. |
| `COPY` | Copia arquivos do contexto de build para a imagem. |
| `RUN` | Executa um comando durante o build (instalar dependências, compilar). |
| `ENV` | Define variáveis de ambiente que existem no build e no container. |
| `ARG` | Variável que existe só durante o build (`--build-arg`). |
| `EXPOSE` | Documenta a porta que a app escuta. Não publica nada sozinho. |
| `USER` | Usuário que vai rodar os próximos comandos e o container. |
| `HEALTHCHECK` | Comando que o Docker roda periodicamente para saber se a app está saudável. |
| `CMD` | Comando padrão ao iniciar o container. Pode ser sobrescrito no `docker run`. |
| `ENTRYPOINT` | Executável fixo do container. O `CMD` vira argumento dele. |

`RUN` acontece no **build**.
`CMD` acontece no **start** do container.
Confundir os dois é o erro número 1 de quem está começando.

## Cache de camadas

O Docker reaproveita uma camada se a instrução e os arquivos envolvidos não mudaram.
Quando uma camada muda, **todas as seguintes** são refeitas.

Por isso, a ordem importa: coloque o que muda pouco em cima e o que muda muito embaixo.

```dockerfile
# ❌ Ruim: qualquer mudança no código reinstala todas as dependências
COPY . .
RUN npm ci

# ✅ Bom: dependências só são reinstaladas quando o package.json muda
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
```

## Multi-stage build

Você usa um estágio para preparar as coisas (instalar, compilar) e copia só o resultado para uma imagem final limpa.
A imagem final fica menor e sem ferramentas de build, o que também reduz a superfície de ataque.

## O Dockerfile da app do curso

Abra [`app/Dockerfile`](../app/Dockerfile):

```dockerfile
# syntax=docker/dockerfile:1

# ---------- Estágio 1: instala só as dependências de produção ----------
FROM node:24-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

# ---------- Estágio 2: imagem final, enxuta ----------
FROM node:24-alpine
ARG APP_VERSION=dev
ENV NODE_ENV=production \
    APP_VERSION=$APP_VERSION
WORKDIR /app

COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src

USER node
EXPOSE 3000

HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://localhost:3000/health || exit 1

CMD ["node", "src/server.js"]
```

O que observar:

- **Tag fixa** (`node:24-alpine`), nunca `latest`, para builds reproduzíveis.
- **`ARG` + `ENV`**: a versão entra no build (`--build-arg APP_VERSION=1.2.0`) e fica disponível para a app em runtime.
- **Imagem base `alpine`**: bem menor que a padrão (baseada em Debian).
- **Manifests primeiro**, depois o código, para aproveitar o cache.
- **`npm ci --omit=dev`**: instalação determinística, sem dependências de desenvolvimento.
- **`USER node`**: o container não roda como root.
- **`CMD` na forma exec** (JSON): o `node` vira o PID 1 e recebe o sinal `SIGTERM` do `docker stop`, permitindo desligar com elegância.
  Na forma shell (`CMD node src/server.js`), quem recebe o sinal é um `sh` intermediário.

## .dockerignore

Funciona como o `.gitignore`, mas para o **contexto de build** (os arquivos enviados ao daemon).
Sem ele, você envia `node_modules`, `.git` e até `.env` com segredos para dentro da imagem.

```text
node_modules
.git
.env
*.md
```

## Boas práticas (checklist)

- [ ] Tag de versão fixa na imagem base.
- [ ] `.dockerignore` presente.
- [ ] Dependências copiadas e instaladas antes do código.
- [ ] Multi-stage quando houver build ou dependências de desenvolvimento.
- [ ] Usuário não-root.
- [ ] `CMD` na forma exec.
- [ ] Nenhum segredo em `ENV`, `ARG` ou `COPY`.
  Segredos entram em runtime, por variável de ambiente ou secret.
- [ ] Junte comandos relacionados num único `RUN` e limpe caches no mesmo passo.

## Exercício

1. Leia o `app/Dockerfile` e explique, linha por linha, o que cada instrução faz.
2. Troque a ordem para `COPY . .` antes do `npm ci` e responda: o que acontece com o cache quando você edita o `server.js`?
   Você vai confirmar isso na prática no próximo módulo.
3. Por que `EXPOSE 3000` não basta para acessar a app pelo navegador?

## Erros comuns

- Usar `RUN` para iniciar a app (`RUN node server.js` trava o build).
- Esquecer o `.dockerignore` e gerar imagens de centenas de MB.
- Usar `latest` e ver o build quebrar do nada quando a imagem base muda.

⬅️ Anterior: [1. Por que Docker](01-por-que-docker.md) · ➡️ Próximo: [3. Build e listar imagens](03-build-e-imagens.md)
