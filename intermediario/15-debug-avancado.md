# 15. Debug avançado

No módulo 5 você aprendeu o básico: `logs`, `exec` e `inspect`.
Agora vamos para os casos difíceis: o container que morre sem dizer por quê, a imagem sem shell, o build que quebra no meio e o container que reinicia sem parar.

## Definições

**Exit code**: o número com que o processo principal terminou.
Ele é a primeira pista de qualquer investigação e aparece em `docker ps -a` e em `docker inspect`.
Códigos acima de 128 significam "morto por um sinal": `128 + número do sinal`.

**OOMKilled**: o kernel matou o processo porque ele passou do limite de memória do container.

**PID 1**: o processo principal do container.
O kernel trata o PID 1 de forma especial: ele **ignora sinais** como `SIGTERM` se não tiver um handler explícito.

**Sidecar de debug**: um container com ferramentas que compartilha a rede (`--network container:`) ou os processos (`--pid container:`) do container investigado, sem alterar a imagem dele.

**`docker debug`**: comando do Docker Desktop que abre um shell cheio de ferramentas dentro de qualquer container ou imagem, inclusive as que não têm shell.

## Tabela de exit codes

| Código | Significado | Causa típica |
|--------|-------------|--------------|
| `0` | Saiu com sucesso | O processo terminou o que tinha para fazer (ou tratou o `SIGTERM` direitinho) |
| `1` | Erro da aplicação | Exceção não tratada, configuração inválida, banco fora do ar |
| `125` | Erro do próprio Docker | Flag inválida, imagem inexistente, conflito de nome |
| `126` | Comando não executável | Arquivo sem permissão de execução ou não é um binário |
| `127` | Comando não encontrado | Erro de digitação no `CMD`, binário que não existe na imagem |
| `137` | `SIGKILL` (128 + 9) | `docker kill`, OOMKilled ou `docker stop` que estourou o tempo limite |
| `139` | `SIGSEGV` (128 + 11) | Segmentation fault, geralmente em código nativo ou binário de arquitetura errada |
| `143` | `SIGTERM` (128 + 15) | O processo morreu pelo `SIGTERM` do `docker stop` sem tratar o sinal |

## Prática

### 1. Reproduzindo cada exit code

```bash
docker run --rm alpine true; echo $?                       # 0
docker run --rm alpine sh -c 'exit 1'; echo $?             # 1
docker run --rm --flag-que-nao-existe alpine true; echo $? # 125
docker run --rm alpine /etc/hostname; echo $?              # 126: exec: "/etc/hostname": permission denied
docker run --rm alpine comando-inexistente; echo $?        # 127: executable file not found in $PATH
docker run --rm alpine sh -c 'sh -c "kill -SEGV \$\$"; exit $?'; echo $?   # 139: Segmentation fault
```

Para ver o `137` e o `143`, e entender o problema do PID 1:

```bash
# 137: docker kill manda SIGKILL direto
docker run -d --name morto alpine sleep 300
docker kill morto
docker inspect morto --format '{{.State.ExitCode}}'   # 137

# 137 também: o sleep é o PID 1, ignora o SIGTERM, e o docker stop
# precisa esperar o tempo limite e mandar SIGKILL
docker run -d --name teimoso alpine sleep 300
time docker stop teimoso                              # demora vários segundos
docker inspect teimoso --format '{{.State.ExitCode}}' # 137

# 143: com --init, um mini init (tini) vira o PID 1 e repassa o SIGTERM ao sleep
docker run -d --name educado --init alpine sleep 300
time docker stop educado                              # instantâneo
docker inspect educado --format '{{.State.ExitCode}}' # 143

# 0: a app do curso trata o SIGTERM e encerra limpa
docker run -d --name app learn-docker:1.0
docker stop app
docker inspect app --format '{{.State.ExitCode}}'     # 0
docker logs app | tail -1                             # SIGTERM recebido, encerrando...

docker rm morto teimoso educado app
```

Se o seu `docker stop` sempre demora o tempo limite inteiro, o processo não está tratando `SIGTERM`.
As saídas são: tratar o sinal na app (como a app do curso faz), usar `CMD` na forma exec (módulo 2) ou rodar com `--init`.

### 2. OOMKilled: o container que "some"

```bash
docker run --name guloso --memory 64m --memory-swap 64m node:24-alpine \
  node -e 'const a = []; while (true) { a.push(Buffer.alloc(10 * 1024 * 1024, 1)); console.log(`${a.length * 10} MB`); }'
# 10 MB ... 50 MB e o processo some, sem mensagem de erro

docker inspect guloso --format 'exit={{.State.ExitCode}} OOMKilled={{.State.OOMKilled}}'
# exit=137 OOMKilled=true
```

A app não escreve nada antes de morrer, porque o kernel a mata com `SIGKILL`.
Por isso, **exit 137 sem log** é quase sempre OOM: confira o campo `OOMKilled`.

### 3. O raio-x do State

```bash
docker inspect guloso --format '{{json .State}}' | jq '{Status, ExitCode, OOMKilled, Error, StartedAt, FinishedAt}'
docker rm guloso
```

```json
{
  "Status": "exited",
  "ExitCode": 137,
  "OOMKilled": true,
  "Error": "",
  "StartedAt": "2026-12-02T01:47:47.653915175Z",
  "FinishedAt": "2026-12-02T01:47:51.678546927Z"
}
```

`StartedAt` e `FinishedAt` mostram quanto tempo o container viveu.
Morreu em milissegundos?
O problema é na inicialização (configuração, variável, arquivo).
Morreu depois de horas?
Pense em vazamento de memória, conexões ou disco.

### 4. Investigando um container que já morreu

Você não consegue fazer `exec` num container parado, mas ainda consegue copiar arquivos dele e abrir a imagem com outro comando.

```bash
docker run --name falhou alpine sh -c 'echo "detalhe do erro" > /tmp/erro.log; exit 2'

# Copia o arquivo do container morto direto para o terminal
docker cp falhou:/tmp/erro.log - | tar -xO
# detalhe do erro

# Abre a mesma imagem com um shell no lugar do comando que falha
docker run --rm -it --entrypoint sh learn-docker:1.0
docker rm falhou
```

### 5. Loops de restart

```bash
# on-failure:3 tenta reiniciar no máximo 3 vezes
docker run -d --name tentativas --restart on-failure:3 alpine sh -c 'echo "tentando subir..."; exit 1'
sleep 8
docker inspect tentativas --format 'status={{.State.Status}} exit={{.State.ExitCode}} restarts={{.RestartCount}}'
# status=exited exit=1 restarts=3
docker logs tentativas        # 4 linhas "tentando subir...": a primeira execução + 3 reinícios

# always reinicia para sempre, com espera crescente entre as tentativas
docker run -d --name loop --restart always alpine sh -c 'echo caindo; sleep 1; exit 1'
docker ps --filter name=loop  # alterna entre "Restarting (1) ..." e "Up 1 second"
docker inspect loop --format 'restarts={{.RestartCount}}'

docker rm -f tentativas loop
```

Um `RestartCount` alto com `Up` de poucos segundos é o sinal clássico de crash loop.
O `restart` esconde o problema: vá direto nos logs.

### 6. docker diff: o que mudou no filesystem?

```bash
docker run -d --name web -p 8080:3000 learn-docker:1.0
docker exec web sh -c 'echo x > /tmp/arquivo-novo'
docker diff web
# C /tmp
# A /tmp/arquivo-novo
```

`A` = adicionado, `C` = alterado, `D` = removido.
É ótimo para descobrir onde uma app escreve antes de ligar o `read_only` (módulo 13) e para detectar alterações suspeitas em um container invadido.

### 7. Imagens sem shell e docker debug

Imagens mínimas (distroless, `scratch`, módulo 12) não têm shell nem ferramentas.

```bash
docker run --rm hello-world sh
# exec: "sh": executable file not found in $PATH
```

O `docker debug` (Docker Desktop 4.33+) injeta uma caixa de ferramentas sem modificar a imagem:

```bash
# Shell interativo dentro do container em execução, com curl, htop, vim, etc.
docker debug web

# Ou rode comandos direto
docker debug -c 'ps aux; curl -s localhost:3000/health' web

# Funciona até em imagens sem shell
docker debug -c 'ls /; file /hello' hello-world
# dev  etc  hello  nix  proc  sys
# /hello: ELF 64-bit LSB executable, ... statically linked
```

A primeira execução baixa a imagem da caixa de ferramentas (algumas centenas de MB).
Tudo que você instala na sessão de debug fica fora do container e some ao sair.

### 8. Sidecar com netshoot (funciona em qualquer Docker)

Se você não tem o Docker Desktop (num servidor Linux, por exemplo), use um sidecar.
O [netshoot](https://github.com/nicolaka/netshoot) é uma imagem com dezenas de ferramentas de rede.

```bash
# Compartilha a REDE do container: localhost é o localhost da app
docker run --rm --network container:web nicolaka/netshoot:v0.17 ss -ltnp
# LISTEN 0 511 *:3000 *:*
docker run --rm --network container:web nicolaka/netshoot:v0.17 curl -s localhost:3000/health
docker run --rm --network container:web nicolaka/netshoot:v0.17 dig +short google.com

# Compartilha os PROCESSOS: enxerga o node da app como PID 1
docker run --rm --pid container:web nicolaka/netshoot:v0.17 ps aux
# PID USER  COMMAND
#   1 1000  node src/server.js

# Os dois juntos, interativo
docker run --rm -it --network container:web --pid container:web nicolaka/netshoot:v0.17
```

```bash
docker rm -f web
```

### 9. Debug de build

```bash
cd app

# Log completo de cada passo, inclusive a saída dos RUN
docker build --progress=plain --no-cache -t learn-docker:1.0 .

# Lint do Dockerfile sem buildar
docker build --check .
```

Um build com erro proposital, em [`exemplos/15-debug/Dockerfile.quebrado`](../exemplos/15-debug/Dockerfile.quebrado):

```bash
docker build -f ../exemplos/15-debug/Dockerfile.quebrado -t learn-docker:quebrado .
```

```text
 > [stage-1 5/5] RUN node --check src/index.js:
9.340 Error: Cannot find module '/app/src/index.js'
--------------------
  14 | >>> RUN node --check src/index.js
--------------------
ERROR: failed to build: ... exit code: 1
```

O BuildKit mostra o passo, a linha do Dockerfile e a saída do comando.
Para investigar por dentro, builde só até o estágio anterior com `--target` e abra um shell:

```bash
docker build --target deps -t learn-docker:deps .
docker run --rm -it learn-docker:deps sh
# ls node_modules, du -sh node_modules, cat package.json...
docker rmi learn-docker:deps
```

## Roteiro de investigação

1. `docker ps -a`: qual o status, o exit code e há quanto tempo?
2. Exit code na tabela: erro da app, do Docker, sinal ou OOM?
3. `docker inspect --format '{{json .State}}'`: `OOMKilled`, `Error`, `StartedAt`/`FinishedAt`, `RestartCount`.
4. `docker logs --tail 50`: a última coisa que a app disse.
5. `docker events --filter container=<nome>`: a sequência de acontecimentos.
6. Container vivo: `docker exec`, `docker debug` ou sidecar netshoot.
7. Container morto: `docker cp` e `docker run --entrypoint sh` na mesma imagem.
8. Problema no build: `--progress=plain`, `--target` e `--check`.

## Exercício

1. Para cada exit code da tabela, escreva um `docker run` que o produza (sem copiar os exemplos).
2. Suba a app com `--memory 20m` e descubra, só com `docker inspect`, se ela foi morta por OOM.
3. Suba a app com `DATABASE_URL=postgres://x:y@banco-que-nao-existe:5432/z` e `--restart on-failure:2`.
   Use logs, `RestartCount` e exit code para explicar o que aconteceu.
4. Use o netshoot com `--network container:` para descobrir em quais portas a app escuta e qual o IP dela.
5. Conserte o `Dockerfile.quebrado` usando só as mensagens de erro do BuildKit.

## Erros comuns

- Olhar só os logs e ignorar o exit code: um 137 sem log é OOM, não bug na app.
- Instalar ferramentas de debug na imagem de produção "para garantir".
  Use `docker debug` ou um sidecar.
- `docker stop` sempre demorando: o processo PID 1 não trata `SIGTERM`.
- Deixar `--restart always` mascarar um crash loop por dias.
- Rodar `docker exec` num container parado e concluir que "o Docker está quebrado".

⬅️ Anterior: [14. Logs e observabilidade](14-logs-e-observabilidade.md) · ➡️ Próximo: [16. Por dentro do Docker](../avancado/16-por-dentro-do-docker.md)
