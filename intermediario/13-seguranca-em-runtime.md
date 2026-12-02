# 13. Segurança em runtime

## O problema

Um container não é uma caixa-forte.
Ele é um processo no kernel do host, com algumas portas trancadas por padrão.
Se a sua app for invadida (uma dependência vulnerável, uma injeção de comando), o atacante herda **tudo** que o container pode fazer.

Segurança em runtime é reduzir esse "tudo" ao mínimo necessário.
O princípio é o do **menor privilégio**: tire o que a app não usa e limite o que ela usa.

## Definições

**Root no container**: por padrão, o processo roda como `uid=0`.
É um root com poderes reduzidos, mas ainda é root: escreve em qualquer lugar da imagem e, se escapar do container, é root no host.

**Capabilities**: o Linux divide os poderes do root em ~40 permissões separadas (`CHOWN`, `NET_BIND_SERVICE`, `SYS_ADMIN`...).
O Docker já entrega um conjunto reduzido por padrão, mas ainda sobra muita coisa que uma app web não usa.

**Filesystem somente leitura (`--read-only`)**: a camada de escrita do container fica bloqueada.
Um atacante não consegue baixar ferramentas, alterar código nem deixar backdoors.

**tmpfs**: um diretório em memória, gravável, que some quando o container para.
É o par do `--read-only` para os poucos lugares onde a app precisa escrever (`/tmp`).

**`no-new-privileges`**: impede que o processo ganhe privilégios depois de iniciar (por exemplo, executando um binário `setuid` como `su` ou `sudo`).

**Limites (cgroups)**: teto de memória, CPU e número de processos.
Protegem o host e os outros containers de uma app descontrolada ou de um ataque de negação de serviço.

**ulimits**: limites por processo herdados do Unix, como o número máximo de arquivos abertos (`nofile`).

## Prática

### 1. Usuário: quem está rodando?

```bash
docker run --rm alpine id
# uid=0(root) gid=0(root) ...

docker run --rm --user 1000:1000 alpine id
# uid=1000 gid=1000 groups=1000

# A imagem do curso já roda como "node" graças ao USER no Dockerfile
docker run --rm learn-docker:1.0 id
# uid=1000(node) gid=1000(node) ...
```

O melhor lugar para definir o usuário é o `USER` no Dockerfile.
O `--user` serve para impor isso em imagens de terceiros.

### 2. Filesystem somente leitura

```bash
docker run --rm --read-only alpine touch /arquivo
# touch: /arquivo: Read-only file system

# Libere só o necessário com tmpfs
docker run --rm --read-only --tmpfs /tmp alpine sh -c 'touch /tmp/ok && echo tmp-ok'
# tmp-ok
```

Volumes continuam graváveis.
O `--read-only` afeta só a camada da imagem.

### 3. Capabilities

```bash
# Veja as capabilities efetivas (bitmask) de um container padrão e de um sem nenhuma
docker run --rm alpine grep CapEff /proc/self/status
# CapEff: 00000000a80425fb
docker run --rm --cap-drop ALL alpine grep CapEff /proc/self/status
# CapEff: 0000000000000000

# Mudar o dono de um arquivo exige a capability CHOWN
docker run --rm alpine chown nobody /etc/hostname && echo ok
# ok
docker run --rm --cap-drop ALL alpine chown nobody /etc/hostname
# chown: /etc/hostname: Operation not permitted

# Tire tudo e devolva só o que precisa
docker run --rm --cap-drop ALL --cap-add CHOWN alpine chown nobody /etc/hostname && echo ok
# ok
```

A receita para produção é sempre `--cap-drop ALL` e depois `--cap-add` só do que a app comprovadamente precisa.
Uma app Node, Python ou Go escutando numa porta acima de 1024 normalmente não precisa de nenhuma.

Capabilities que aparecem com frequência:

| Capability | Para quê |
|------------|----------|
| `NET_BIND_SERVICE` | Escutar em portas abaixo de 1024 (80, 443) |
| `CHOWN`, `SETUID`, `SETGID` | Entrypoints que trocam de usuário (ex.: imagens oficiais de bancos) |
| `SYS_ADMIN` | Quase root completo. Se alguém pedir, desconfie |

### 4. no-new-privileges

```bash
docker run --rm alpine grep NoNewPrivs /proc/self/status
# NoNewPrivs: 0
docker run --rm --security-opt no-new-privileges alpine grep NoNewPrivs /proc/self/status
# NoNewPrivs: 1
```

Com `NoNewPrivs: 1`, o kernel ignora o bit `setuid` dos binários.
Mesmo que a imagem tenha um `sudo` esquecido, ele não vai elevar privilégios.

### 5. Limites de memória, CPU e processos

```bash
# O Docker traduz as flags em arquivos de cgroup que o kernel respeita
docker run --rm --memory 128m --cpus 0.5 alpine \
  sh -c 'cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/cpu.max'
# 134217728      (128 MiB)
# 50000 100000   (50 ms de CPU a cada 100 ms = meio núcleo)
```

Agora uma "fork bomb" controlada: o script tenta criar 50 processos, mas o container só pode ter 20.

```bash
docker run --rm --pids-limit 20 alpine \
  sh -c 'for i in $(seq 1 50); do sleep 5 & done; wait'
# sh: can't fork: Resource temporarily unavailable
```

Sem o `--pids-limit`, uma fork bomb de verdade esgota a tabela de processos e trava o host inteiro.

### 6. ulimits

```bash
docker run --rm --ulimit nofile=256:256 alpine sh -c 'ulimit -n'
# 256
```

### 7. Os dois grandes perigos: docker.sock e --privileged

Montar o socket do Docker dá ao container controle total do daemon do host.

```bash
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock docker:cli \
  docker info --format 'O container enxerga {{.Containers}} containers do host'
```

Quem controla o daemon pode subir um container `--privileged` montando o `/` do host.
Na prática, **acesso ao docker.sock é root no host**.
Só monte o socket em ferramentas em que você confia totalmente (proxies como Traefik, visualizadores de logs), de preferência somente leitura e atrás de um proxy de socket que filtra a API.

`--privileged` desliga quase todas as proteções: todas as capabilities, todos os devices, sem seccomp e sem AppArmor.

```bash
docker run --rm alpine sh -c 'ls /dev | wc -l'                 # 15
docker run --rm --privileged alpine sh -c 'ls /dev | wc -l'    # 169: discos e devices do host

docker run --rm alpine mount -t tmpfs none /mnt
# mount: permission denied (are you root?)
docker run --rm --privileged alpine sh -c 'mount -t tmpfs none /mnt && echo montou'
# montou
```

Use `--privileged` só para casos muito específicos (Docker-in-Docker em laboratório, ferramentas de sistema) e nunca para a sua app.

### 8. Tudo junto: a app endurecida com Compose

O arquivo [`exemplos/13-seguranca-em-runtime/compose.hardened.yaml`](../exemplos/13-seguranca-em-runtime/compose.hardened.yaml) aplica tudo isso na app e no Postgres:

```yaml
services:
  app:
    build: ../../app
    user: "1000:1000"
    read_only: true
    tmpfs:
      - /tmp:size=16m
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
    pids_limit: 100
    mem_limit: 256m
    cpus: 0.5
    ulimits:
      nofile:
        soft: 1024
        hard: 1024

  db:
    image: postgres:17-alpine
    user: postgres                 # pula a etapa do entrypoint que roda como root
    read_only: true
    tmpfs:
      - /tmp
      - /var/run/postgresql        # socket e lock do Postgres
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
    pids_limit: 200
    mem_limit: 512m
```

Suba e confirme que tudo continua funcionando:

```bash
cd exemplos/13-seguranca-em-runtime
docker compose -f compose.hardened.yaml up -d --build --wait

curl localhost:3000                      # "storage": "postgres", tudo normal

docker compose -f compose.hardened.yaml exec app touch /app/x
# touch: /app/x: Read-only file system
docker compose -f compose.hardened.yaml exec app \
  sh -c 'grep -E "CapEff|NoNewPrivs" /proc/self/status'
# CapEff:     0000000000000000
# NoNewPrivs: 1

docker stats --no-stream
# a app usa ~13 MiB de 256 MiB, ~11 de 100 processos

docker compose -f compose.hardened.yaml down -v
```

Repare no truque do Postgres: a imagem oficial começa como root para ajustar permissões e depois troca para o usuário `postgres` (por isso precisaria de `CHOWN`, `SETUID` e `SETGID`).
Com `user: postgres`, ela já começa sem privilégios e roda com zero capabilities.

## Checklist de runtime

- [ ] Usuário não-root (`USER` no Dockerfile ou `user:` no Compose).
- [ ] `read_only: true` com `tmpfs` só onde precisa escrever.
- [ ] `cap_drop: [ALL]` e `cap_add` mínimo.
- [ ] `no-new-privileges:true`.
- [ ] Limites de memória, CPU e `pids_limit`.
- [ ] Nada de `privileged: true` ou `docker.sock` na app.
- [ ] Portas de banco e serviços internos sem publicação no host.

## Exercício

1. Rode `docker run --rm --cap-drop ALL nginx:alpine` e leia o erro.
   Descubra quais capabilities o nginx precisa (dica: `CHOWN`, `SETUID`, `SETGID`, `NET_BIND_SERVICE`) e suba com o mínimo.
2. Suba o `compose.hardened.yaml`, gere visitas e tente criar um arquivo em `/app`, `/tmp` e `/home/node` dentro da app.
   Explique cada resultado.
3. Limite a app a `--memory 32m` e faça um teste de carga leve com `for i in $(seq 1 200); do curl -s localhost:3000 > /dev/null; done`.
   Ela aguenta?
4. Compare o `CapEff` de `alpine`, `alpine --cap-drop ALL` e `alpine --privileged`.

## Erros comuns

- App que escreve em disco (cache, uploads, PID file) quebra com `read_only`.
  Descubra onde ela escreve com `docker diff <container>` (módulo 15) e libere só esses caminhos com tmpfs ou volume.
- Usar `--cap-drop ALL` em imagens que trocam de usuário no entrypoint e ver `operation not permitted`.
  Rode direto com o usuário final ou devolva só as capabilities necessárias.
- Montar `docker.sock` "só para facilitar" em containers de app.
- Esquecer que `--memory` sem `--pids-limit` ainda deixa uma fork bomb travar o host.
- Achar que rodar como root dentro do container "não tem problema porque é isolado".

⬅️ Anterior: [12. Imagens mínimas](12-imagens-minimas.md) · ➡️ Próximo: [14. Logs e observabilidade](14-logs-e-observabilidade.md)
