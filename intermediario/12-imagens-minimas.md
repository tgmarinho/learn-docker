# 12. Imagens mínimas

Uma imagem menor baixa mais rápido, sobe mais rápido e, principalmente, carrega menos coisa que um atacante possa usar.
Neste módulo você vai buildar a **mesma** app em quatro bases diferentes e comparar tamanho, segurança e facilidade de debug com números reais.

Os arquivos estão em [`exemplos/12-imagens-minimas/`](../exemplos/12-imagens-minimas/).

## Definições

**Imagem "cheia"** (`node:24`, `python:3.13`): baseada em Debian completo, com compiladores, `git`, `curl`, Python e centenas de pacotes.
Ótima para buildar, exagerada para rodar.

**Slim** (`node:24-trixie-slim`): Debian com só o essencial.
Meio-termo comum.

**Alpine** (`node:24-alpine`): baseada no Alpine Linux, que usa `musl` no lugar da `glibc` e `busybox` para os comandos básicos.
Muito pequena, mas a `musl` às vezes causa incompatibilidade com bibliotecas nativas.

**Distroless** (`gcr.io/distroless/...`): só o runtime da linguagem e as bibliotecas mínimas.
**Sem shell, sem gerenciador de pacotes, sem `wget`.**
Mantidas pelo Google, baseadas em Debian.

**Scratch**: a imagem vazia.
Só funciona com binários estáticos (Go, Rust), que não dependem de nada do sistema.

**Superfície de ataque**: tudo o que existe na imagem e poderia ser explorado.
Um invasor que consegue executar código num container com `sh`, `wget` e `apk` baixa e roda o que quiser.
Num container distroless ou scratch, não há nada disso.

## As quatro variantes

| Arquivo | Base de runtime | Observação |
|---------|-----------------|------------|
| `app/Dockerfile` (o do curso) | `node:24-alpine` | O que você usou até aqui |
| [`Dockerfile.debian`](../exemplos/12-imagens-minimas/Dockerfile.debian) | `node:24` | Estágio único, imagem cheia |
| [`Dockerfile.distroless`](../exemplos/12-imagens-minimas/Dockerfile.distroless) | `gcr.io/distroless/nodejs24-debian13:nonroot` | Mesma app Node, sem shell |
| [`Dockerfile.scratch`](../exemplos/12-imagens-minimas/Dockerfile.scratch) | `scratch` | Uma versão mínima da app em Go ([`go/main.go`](../exemplos/12-imagens-minimas/go/main.go)) |

Pontos do Dockerfile distroless que merecem atenção:

```dockerfile
# Dependências instaladas numa base com a MESMA libc (Debian 13, glibc) do distroless
FROM node:24-trixie-slim AS deps
# ...npm ci --omit=dev

# :nonroot já roda como o usuário 65532
FROM gcr.io/distroless/nodejs24-debian13:nonroot
# ...copia node_modules e src

# Sem wget: o health check usa o próprio Node
HEALTHCHECK CMD ["/nodejs/bin/node", "-e", "fetch('http://localhost:3000/health').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"]

# O ENTRYPOINT da imagem já é o node: o CMD é só o script
CMD ["src/server.js"]
```

E do scratch:

```dockerfile
FROM golang:1.27-alpine AS build
# ...
RUN CGO_ENABLED=0 go build -ldflags="-s -w" -o /server .   # binário estático

FROM scratch
COPY --from=build /server /server
USER 65532:65532                    # scratch não tem /etc/passwd: UID numérico
HEALTHCHECK CMD ["/server", "healthcheck"]   # o próprio binário faz o check
ENTRYPOINT ["/server"]
```

## Prática

```bash
cd exemplos/12-imagens-minimas

docker build -t learn-docker:alpine ../../app
docker build -f Dockerfile.debian -t learn-docker:debian ../../app
docker build -f Dockerfile.distroless -t learn-docker:distroless ../../app
docker build -f Dockerfile.scratch -t learn-docker:scratch go

docker images learn-docker
```

### Resultado medido

Medido nesta máquina (Apple Silicon, `linux/arm64`).
"No disco" é o que o `docker images` mostra; "comprimido" é aproximadamente o que um `docker pull` baixa (`docker save <imagem> | gzip | wc -c`).

| Variante | No disco | Comprimido | Shell | Usuário |
|----------|---------:|-----------:|:-----:|---------|
| `node:24` (Debian) | 1,14 GB | 392,8 MB | sim | `node` |
| `node:24-alpine` | 168 MB | 60,5 MB | sim (`busybox`) | `node` |
| distroless Node 24 | 162 MB | 55,7 MB | **não** | `65532` |
| Go em `scratch` | **6,55 MB** | **2,7 MB** | **não** | `65532` |

O que esses números ensinam:

- Sair da imagem cheia para alpine ou distroless já corta **85%** do tamanho.
  É a mudança com maior retorno e menor esforço.
- Distroless e alpine têm quase o mesmo tamanho: o binário do Node (cerca de 120 MB) domina.
  O ganho do distroless não é tamanho, é **não ter shell nem gerenciador de pacotes**.
- Scratch é imbatível, mas exige uma linguagem que gere binário estático.

### Rodar e confirmar que tudo funciona

```bash
docker run -d --name app-distroless -p 8080:3000 learn-docker:distroless
docker run -d --name app-scratch -p 8081:3000 learn-docker:scratch

curl localhost:8080      # mesma app Node de sempre
curl localhost:8081      # "message": "Olá de uma imagem scratch!"

# Espere uns 15 segundos e confira o health check (que não usa wget)
docker ps --format '{{.Names}}\t{{.Status}}'
```

### Sem shell: e agora, como debugar?

```bash
docker exec app-distroless sh
# exec: "sh": executable file not found in $PATH
```

Esse é o preço da imagem mínima.
Há duas saídas.

**1. `docker debug`** (Docker Desktop): injeta um shell com ferramentas num container, sem alterar a imagem.

```bash
docker debug app-distroless
# dentro: ls /app, ps aux, curl, vim... tudo disponível só nesta sessão
```

Exemplo não interativo:

```bash
docker debug -c "whoami; ls /app; ps aux | head -3" app-distroless
```

```text
root
node_modules  package.json  src
USER       PID ... COMMAND
nonroot      1 ... /nodejs/bin/node src/server.js
```

**2. Container auxiliar compartilhando namespaces** (funciona em qualquer Docker Engine):

```bash
# Mesmo namespace de processos e de rede do container alvo
docker run --rm -it --pid=container:app-distroless --network=container:app-distroless busybox sh
# dentro:
ps                                  # vê o node como PID 1
wget -qO- localhost:3000/health     # "localhost" é o container alvo
```

Para ler o sistema de arquivos do alvo por `/proc/1/root`, o auxiliar precisa da capability `SYS_PTRACE`:

```bash
docker run --rm --pid=container:app-distroless --cap-add SYS_PTRACE busybox ls /proc/1/root/app
```

### Inspecionar camadas com dive

O [dive](https://github.com/wagoodman/dive) mostra cada camada, o que ela adicionou e quanto espaço foi desperdiçado (arquivos criados numa camada e apagados em outra).

```bash
# Interativo (navegue com as setas e Tab)
docker run --rm -it -v /var/run/docker.sock:/var/run/docker.sock wagoodman/dive:v0.13.1 learn-docker:debian

# Modo CI: dá nota e falha se passar dos limites
docker run --rm -e CI=true -v /var/run/docker.sock:/var/run/docker.sock wagoodman/dive:v0.13.1 learn-docker:debian
```

```text
efficiency: 99.4766 %
wastedBytes: 7679944 bytes (7.7 MB)
Result:PASS [Total:3] [Passed:2] [Failed:0] [Warn:0] [Skipped:1]
```

Limpeza:

```bash
docker rm -f app-distroless app-scratch
```

## Qual escolher

| Situação | Recomendação |
|----------|--------------|
| Começando, ou precisa de shell para operar | `alpine` ou `slim` |
| Dependências nativas que quebram com `musl` | `slim` (Debian) |
| Produção com foco em segurança | distroless |
| Go, Rust ou outro binário estático | `scratch` ou `distroless/static` |
| Estágio de build | imagem cheia, sem culpa: ela não vai para produção |

## Exercício

1. Builde as quatro variantes e reproduza a tabela de tamanhos na sua máquina.
2. Rode `docker history` na variante debian e descubra qual camada é a maior.
3. Liste as variáveis de ambiente do processo Node no distroless com `cat /proc/1/environ | tr '\0' '\n'`.
   Com `docker debug`, o shell entra como root e recebe `Permission denied`: use `--preserve-user` (mesmo usuário do processo) ou `--privileged`.
   Com o container auxiliar, use `--cap-add SYS_PTRACE`.
4. Troque `FROM scratch` por `FROM gcr.io/distroless/static-debian13:nonroot` no exemplo Go e compare o tamanho.
   O que essa base acrescenta?

## Erros comuns

- Instalar dependências em alpine (`musl`) e copiar para uma base Debian (`glibc`), ou o contrário.
  Bibliotecas nativas quebram com erros de símbolo ou `not found` enganosos.
  Use a mesma família no build e no runtime.
- Esquecer que o distroless não tem `wget` nem `curl` e manter um `HEALTHCHECK` que depende deles: o container fica `unhealthy` para sempre.
- Binário Go com `CGO_ENABLED=1` (o padrão em alguns ambientes) numa imagem scratch: `no such file or directory` ao iniciar, porque falta a libc.
- Em scratch, falta também `/etc/ssl/certs`: chamadas HTTPS falham.
  Copie os certificados do estágio de build ou use `distroless/static`.
- Escolher a imagem só pelo tamanho.
  O ganho real é ter menos coisa para atualizar, auditar e explorar.

⬅️ Anterior: [11. BuildKit avançado](11-buildkit-avancado.md) · ➡️ Próximo: [13. Segurança em runtime](13-seguranca-em-runtime.md)
