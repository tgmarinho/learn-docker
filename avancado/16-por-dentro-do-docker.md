# 16. Por dentro do Docker

Até aqui o Docker foi uma caixa preta: você pede um container e ele aparece.
Neste módulo você abre a caixa.
No fim, vai montar um "container" na mão, só com ferramentas do Linux, e entender que container não é uma tecnologia mágica: é um **processo comum com isolamento e limites aplicados pelo kernel**.

## Definições

### A cadeia de componentes

```text
docker (CLI)
   │  API REST (unix:///var/run/docker.sock)
   ▼
dockerd ─────────── imagens, redes, volumes, build, API
   │  gRPC
   ▼
containerd ──────── ciclo de vida dos containers, snapshots, pull de imagens
   │
   ▼
containerd-shim-runc-v2 ── um por container: mantém o container vivo se o containerd reiniciar
   │
   ▼
runc ────────────── cria namespaces e cgroups, faz o exec do processo e SAI
   │
   ▼
seu processo (PID 1 do container), filho do shim
```

- **dockerd**: o daemon que você conhece, que recebe a API e orquestra o resto.
- **containerd**: runtime de alto nível, também usado pelo Kubernetes.
- **shim**: processo pai de cada container, que guarda o exit code e segura stdin/stdout.
- **runc**: runtime de baixo nível, que lê uma especificação, monta o isolamento, inicia o processo e termina.

### OCI (Open Container Initiative)

O padrão que permite que imagens buildadas pelo Docker rodem no Podman, no containerd ou no Kubernetes.

- **Image spec**: como uma imagem é guardada (manifest, config e camadas em tar, endereçados por hash sha256).
- **Runtime spec**: como um runtime (runc, crun, gVisor, Kata) deve executar um "bundle" (um rootfs + um `config.json`).
- **Distribution spec**: a API HTTP dos registries (o `/v2/` que você usou no módulo 7).

### Namespaces: o que o processo enxerga

| Namespace | Isola | Efeito no container |
|-----------|-------|---------------------|
| `pid` | Árvore de processos | A app é o PID 1 e não vê processos do host |
| `net` | Interfaces, IPs, portas, rotas | Cada container tem seu próprio `eth0` e `localhost` |
| `mnt` | Pontos de montagem | O container vê o próprio sistema de arquivos como `/` |
| `uts` | Hostname | `hostname` devolve o ID do container |
| `ipc` | Memória compartilhada, filas | Processos de containers diferentes não trocam IPC |
| `user` | UIDs e GIDs | Root dentro pode ser um usuário comum fora (módulo 18) |
| `cgroup` | Visão da hierarquia de cgroups | O container vê o próprio cgroup como raiz |

### cgroups v2: quanto o processo pode usar

Namespaces escondem.
cgroups **limitam e medem**: memória, CPU, I/O e quantidade de processos.
Quando você passa `--memory 256m`, o Docker escreve `268435456` no arquivo `memory.max` do cgroup do container, e o kernel faz o resto (inclusive matar o processo por OOM).

### overlay2: camadas viram um sistema de arquivos

Cada camada da imagem é um diretório somente leitura (`LowerDir`).
O container ganha uma camada de escrita própria (`UpperDir`).
O OverlayFS empilha tudo e entrega uma visão única (`MergedDir`), que vira o `/` do container.
Ao alterar um arquivo da imagem, ele é copiado para a camada de escrita antes (copy-on-write).
É por isso que dez containers da mesma imagem não ocupam dez vezes o espaço.

## Prática

> No macOS e no Windows, o "host" Linux é a VM do Docker Desktop.
> Para enxergá-la, usamos um container privilegiado com `--pid=host` e `nsenter`.
> Isso equivale a ser root no host: só faça em laboratório e apenas leia.

Suba a app com limites, para ter o que inspecionar:

```bash
cd app
docker build -t learn-docker:1.0 .
docker run -d --name web --memory 256m --cpus 0.5 learn-docker:1.0
```

### 1. A cadeia de processos

```bash
# PID do processo da app, visto pelo host
docker inspect web --format '{{.State.Pid}}'

# A árvore de processos da VM: dockerd, containerd e um shim por container
docker run --rm --privileged --pid=host alpine \
  sh -c 'ps -o pid,ppid,args | grep -E "dockerd|containerd|node src" | grep -v grep | cut -c1-110'
```

Saída (resumida):

```text
  248   141 /usr/bin/containerd --config /etc/containerd/containerd.toml
  266   141 /usr/local/bin/dockerd --config-file /run/config/docker/daemon.json
75055     1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id 87bdb8e586d8...
75077 75055 {MainThread} node src/server.js
```

Repare: o pai do `node` é o **shim**, não o `dockerd`.
O `runc` não aparece porque já terminou o trabalho dele.
Dentro do container, esse mesmo processo é o PID 1:

```bash
docker exec web ps aux
```

### 2. Namespaces

Cada namespace é identificado por um número de inode.
Compare os do host (PID 1 da VM) com os do container:

```bash
PID=$(docker inspect web --format '{{.State.Pid}}')
docker run --rm --privileged --pid=host alpine sh -c "
  for n in pid net mnt uts user; do
    echo \"\$n  host=\$(readlink /proc/1/ns/\$n)  container=\$(readlink /proc/$PID/ns/\$n)\"
  done"
```

```text
pid  host=pid:[4026531836]  container=pid:[4026535298]
net  host=net:[4026531833]  container=net:[4026535300]
mnt  host=mnt:[4026531832]  container=mnt:[4026535295]
uts  host=uts:[4026531838]  container=uts:[4026535296]
user host=user:[4026531837]  container=user:[4026531837]
```

Todos diferentes, **menos o `user`**: por padrão, o root do container é o mesmo root do host.
Guarde isso para o módulo 18.

Namespaces também podem ser **compartilhados** entre containers.
É assim que ferramentas de debug (e os pods do Kubernetes) funcionam:

```bash
# Um container novo que enxerga os processos e a rede do "web"
docker run --rm --pid container:web --network container:web alpine \
  sh -c 'ps aux; wget -qO- localhost:3000/health'
```

### 3. cgroups

```bash
docker exec web cat /sys/fs/cgroup/memory.max   # 268435456 (256 MB)
docker exec web cat /sys/fs/cgroup/cpu.max      # 50000 100000 (50 ms a cada 100 ms = meia CPU)
docker exec web cat /sys/fs/cgroup/memory.current

# Limite de processos: protege o host contra fork bomb
docker run --rm --pids-limit 10 alpine \
  sh -c 'for i in $(seq 20); do sleep 30 & done' 2>&1 | tail -1
```

O último comando termina com `can't fork: Resource temporarily unavailable`: o kernel recusou o 11º processo.

### 4. overlay2 e camadas

```bash
docker inspect web --format '{{.GraphDriver.Name}}'
docker inspect web --format '{{json .GraphDriver.Data}}' | jq

# Crie um arquivo no container e veja o que mudou em relação à imagem
docker exec web sh -c 'echo oi > /tmp/novo.txt'
docker diff web          # A = adicionado, C = alterado, D = removido

# O arquivo mora na camada de escrita (UpperDir), dentro da VM
UPPER=$(docker inspect web --format '{{.GraphDriver.Data.UpperDir}}')
docker run --rm --privileged --pid=host alpine nsenter -t 1 -m ls -la "$UPPER/tmp"
```

> Se o seu Docker usa o **containerd image store** (opção do Docker Desktop), o `GraphDriver` mostra um snapshotter do containerd em vez de `overlay2`.
> O conceito é o mesmo.

### 5. Uma imagem é só JSON e tarballs (layout OCI)

```bash
mkdir -p /tmp/oci && cd /tmp/oci
docker save learn-docker:1.0 -o img.tar && tar -xf img.tar
ls                      # blobs  index.json  manifest.json  oci-layout  repositories
cat oci-layout          # {"imageLayoutVersion": "1.0.0"}

# index.json aponta para o manifest, que aponta para o config e as camadas
MANIFEST=$(jq -r '.manifests[0].digest' index.json | cut -d: -f2)
jq '{mediaType, config: .config.digest, layers: [.layers[].digest]}' blobs/sha256/$MANIFEST

# O config guarda tudo que você escreveu no Dockerfile
CONFIG=$(jq -r '.config.digest' blobs/sha256/$MANIFEST | cut -d: -f2)
jq '{architecture, user: .config.User, cmd: .config.Cmd, env: .config.Env}' blobs/sha256/$CONFIG
jq -r '.history[] | select(.empty_layer != true) | .created_by' blobs/sha256/$CONFIG | cut -c1-80

# A última camada é um tar com exatamente o que o "COPY src ./src" adicionou
LAYER=$(jq -r '.layers[-1].digest' blobs/sha256/$MANIFEST | cut -d: -f2)
tar -tf blobs/sha256/$LAYER

cd - && rm -rf /tmp/oci
```

O `jq` é instalado com `brew install jq` (macOS) ou `apt install jq` (Linux).

### 6. Ponto alto: um container na mão

Vamos repetir o que o runc faz, usando só ferramentas do Linux:

1. **rootfs**: um diretório com os arquivos de uma imagem (`docker export`).
2. **cgroup**: limites de memória e de processos.
3. **namespaces**: `unshare` cria pid, mnt, uts, ipc e net novos.
4. **chroot**: o processo passa a enxergar o rootfs como `/`.

O script está em [`exemplos/16-por-dentro/container-na-mao.sh`](../exemplos/16-por-dentro/container-na-mao.sh).
Ele roda dentro de um container privilegiado de laboratório (precisamos de um Linux com permissão para criar namespaces e cgroups):

```bash
cd exemplos/16-por-dentro

# 1. Exporta o sistema de arquivos do alpine para um tar
docker export $(docker create --name rootfs alpine) -o rootfs.tar
docker rm rootfs

# 2. Roda o script no laboratório
docker run --rm -it --privileged -v "$PWD":/lab alpine sh /lab/container-na-mao.sh
```

Você cai num shell `[meu-container] #`.
Explore:

```bash
hostname                 # meu-container
ps aux                   # só dois processos, e o seu shell é o PID 1
cat /proc/self/cgroup    # 0::/meu-container
ip addr                  # só interfaces sem conexão: rede isolada
for i in $(seq 30); do sleep 60 & done   # can't fork: o pids.max=20 do cgroup barrou
exit
```

```bash
rm rootfs.tar
```

Saída esperada do `ps aux`:

```text
PID   USER     TIME  COMMAND
    1 root      0:00 /bin/sh
    5 root      0:00 ps aux
```

Isso é, essencialmente, um container.
O que o Docker adiciona por cima: `pivot_root` em vez de `chroot` (mais seguro), rede com `veth` e bridge, camadas com overlay, remoção de capabilities, seccomp, healthcheck, logs, API e registry.

Limpeza:

```bash
docker rm -f web
```

## Exercício

1. Descubra o PID do container `web` no host e confirme, pelos inodes, quais namespaces ele **não** compartilha com o host.
2. Suba um container com `--memory 64m` e leia o `memory.max` e o `memory.current` dele.
3. Rode `docker save` na imagem `alpine` e conte quantas camadas ela tem.
   Compare com a `learn-docker`.
4. No container na mão, troque `20` por `5` no `pids.max` do script e veja o limite mudar.
5. Responda: por que um processo que escapa do `chroot` é mais perigoso que um que escapa do `pivot_root`?
   Pesquise.

## Erros comuns

- Achar que o container "tem um kernel".
  Ele usa o kernel do host; por isso um container Linux não roda nativamente no macOS sem a VM.
- Achar que `dockerd` é o pai dos processos dos containers.
  É o shim, e é por isso que é possível atualizar o daemon com containers rodando (`live-restore`).
- Esquecer que, sem user namespace, root no container é root no host.
  O isolamento depende de namespaces, capabilities e seccomp juntos.
- Usar `--privileged` e `--pid=host` fora de laboratório: isso desliga o isolamento (módulo 18).

⬅️ Anterior: [15. Debug avançado](../intermediario/15-debug-avancado.md) · ➡️ Próximo: [17. Supply chain](17-supply-chain.md)
