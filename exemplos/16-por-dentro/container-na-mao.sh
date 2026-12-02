#!/bin/sh
# Monta um "container" usando só ferramentas do Linux: namespaces + cgroup + chroot.
# Roda DENTRO de um container privilegiado de laboratório (veja o módulo 16).
# Espera o rootfs exportado em /lab/rootfs.tar.
set -eu

ROOTFS=/meu-container
CGROUP=/sys/fs/cgroup/meu-container

apk add --no-cache -q util-linux >/dev/null

# 1. Sistema de arquivos: o rootfs de uma imagem é só um diretório com arquivos.
mkdir -p "$ROOTFS"
tar -xf /lab/rootfs.tar -C "$ROOTFS"

# 2. cgroup v2: limita memória e quantidade de processos.
#    Move o shell atual para um cgroup "folha", porque no v2 um cgroup com
#    processos não pode distribuir controllers para filhos.
mkdir -p /sys/fs/cgroup/lab
echo $$ > /sys/fs/cgroup/lab/cgroup.procs
echo "+memory +pids" > /sys/fs/cgroup/cgroup.subtree_control
mkdir -p "$CGROUP"
echo 50M > "$CGROUP/memory.max"
echo 20 > "$CGROUP/pids.max"
echo $$ > "$CGROUP/cgroup.procs"

# 3. Namespaces + chroot: o processo passa a ter seus próprios PIDs, hostname,
#    pontos de montagem, IPC e rede, e enxerga o rootfs como "/".
exec unshare --pid --fork --mount --uts --ipc --net \
  --mount-proc="$ROOTFS/proc" \
  chroot "$ROOTFS" /bin/sh -c '
    hostname meu-container
    export PS1="[meu-container] # "
    echo "hostname: $(hostname)"
    echo "cgroup: $(cat /proc/self/cgroup)"
    exec /bin/sh
  '
