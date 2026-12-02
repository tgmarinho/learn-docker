# 18. Rootless, seccomp e AppArmor

No módulo 16 você viu que o root de um container, por padrão, **é o mesmo root do host**, só que cercado.
No módulo 13 você removeu capabilities e deixou o filesystem somente leitura.
Agora vamos às camadas de defesa que ficam no kernel e no próprio daemon.

## Definições

O isolamento de um container é feito em camadas.
Se uma falhar, as outras seguram:

| Camada | O que faz | Padrão no Docker |
|--------|-----------|------------------|
| Namespaces | Esconde processos, rede, arquivos | Ligado |
| cgroups | Limita recursos | Ligado (sem limites definidos) |
| Capabilities | Divide os poderes do root em ~40 pedaços | Só 14 liberadas |
| **seccomp** | Filtra quais **syscalls** o processo pode chamar | Perfil padrão bloqueia dezenas de syscalls perigosas |
| **AppArmor / SELinux** | Controle de acesso obrigatório (MAC) por caminho e operação | `docker-default` (AppArmor) quando o host suporta |
| **User namespace** | Root dentro vira um usuário sem privilégio fora | **Desligado** |
| **Rootless** | O próprio daemon roda sem root | **Desligado** |

**Syscall**: a forma como um processo pede algo ao kernel (`open`, `mount`, `chmod`, `unshare`...).
Uma falha de kernel explorável normalmente começa por uma syscall pouco usada.

**seccomp (secure computing mode)**: um filtro BPF aplicado ao processo que decide, para cada syscall, se permite, nega com erro ou mata o processo.
O perfil padrão do Docker é uma **allowlist**: libera umas 300 syscalls comuns e nega o resto (como `mount`, `unshare`, `reboot`, `kexec_load`).

**AppArmor**: módulo de segurança do kernel (Ubuntu, Debian, SUSE) que restringe o que um programa pode acessar por caminho de arquivo, rede e capabilities.
O Docker aplica o perfil `docker-default` automaticamente quando o host tem AppArmor.
Em distros da família Red Hat, o equivalente é o **SELinux**.

**User namespace remap (`userns-remap`)**: configuração do daemon que mapeia o UID 0 de todos os containers para uma faixa de UIDs sem privilégio no host (ex.: 100000-165535).
Se alguém escapar do container, escapa como um "ninguém".

**Rootless mode**: o `dockerd`, o `containerd` e os containers rodam todos como um usuário comum.
Mesmo uma falha no daemon não entrega root no host.
Usa user namespaces, `slirp4netns`/`pasta` para rede e `rootlesskit` para mapear portas.

## Prática

### 1. Veja as camadas ligadas no seu daemon e num container

```bash
docker info --format '{{.SecurityOptions}}'
# [name=seccomp,profile=builtin name=cgroupns]   (no Linux com AppArmor aparece também name=apparmor)

docker run --rm alpine grep -E 'Seccomp|CapEff|NoNewPrivs' /proc/self/status
```

```text
CapEff:     00000000a80425fb   <- só as 14 capabilities padrão
NoNewPrivs: 0
Seccomp:    2                  <- 2 = filtro seccomp ativo
```

O perfil padrão em ação:

```bash
docker run --rm alpine unshare --user true                  # Operation not permitted (seccomp)
docker run --rm alpine sh -c 'mount -t tmpfs none /mnt'     # permission denied (falta CAP_SYS_ADMIN)
```

### 2. Um perfil seccomp customizado

Perfis são arquivos JSON passados com `--security-opt seccomp=arquivo.json`.
Os exemplos estão em [`exemplos/18-seguranca-kernel/`](../exemplos/18-seguranca-kernel/).

**Versão didática**: libera tudo e bloqueia só a família `chmod`.

```json
{
  "defaultAction": "SCMP_ACT_ALLOW",
  "syscalls": [
    {
      "names": ["chmod", "fchmod", "fchmodat", "fchmodat2"],
      "action": "SCMP_ACT_ERRNO",
      "errnoRet": 1
    }
  ]
}
```

```bash
cd exemplos/18-seguranca-kernel
TESTE='touch /tmp/a && chmod 600 /tmp/a && echo "chmod funcionou"'

docker run --rm alpine sh -c "$TESTE"
# chmod funcionou

docker run --rm --security-opt seccomp=bloqueia-chmod.json alpine sh -c "$TESTE"
# chmod: /tmp/a: Operation not permitted
```

> ⚠️ O perfil didático tem `defaultAction: ALLOW`: ele **substitui** o padrão e libera `unshare`, `mount` e todo o resto.
> É pior que o perfil padrão.
> Serve só para entender o mecanismo.

**Versão de produção**: parta do perfil padrão do Docker e só **remova** permissões.
O script [`gerar-perfil-sem-chmod.sh`](../exemplos/18-seguranca-kernel/gerar-perfil-sem-chmod.sh) baixa o perfil oficial e tira a família `chmod` da allowlist:

```bash
./gerar-perfil-sem-chmod.sh

docker run --rm --security-opt seccomp=perfil-sem-chmod.json alpine sh -c "$TESTE"
# chmod: /tmp/a: Operation not permitted
docker run --rm --security-opt seccomp=perfil-sem-chmod.json alpine unshare --user true
# Operation not permitted  <- as proteções padrão continuam valendo

# A app funciona normalmente com o perfil endurecido
docker run -d --name web -p 8080:3000 --security-opt seccomp=perfil-sem-chmod.json learn-docker:1.0
curl localhost:8080/health
docker rm -f web
rm default.json perfil-sem-chmod.json
```

No Compose:

```yaml
services:
  app:
    security_opt:
      - seccomp=./perfil-sem-chmod.json
      - no-new-privileges:true
```

Como descobrir quais syscalls a sua app precisa?
Rode-a sob carga com `strace -f -c` ou use ferramentas que geram perfis a partir do comportamento observado (Inspektor Gadget, o Security Profiles Operator no Kubernetes).

### 3. Os anti-padrões: `seccomp=unconfined` e `--privileged`

```bash
docker run --rm --security-opt seccomp=unconfined alpine grep Seccomp /proc/self/status
# Seccomp: 0  <- nenhum filtro

docker run --rm --privileged alpine grep -E 'Seccomp|CapEff' /proc/self/status
# CapEff: 000001ffffffffff  <- TODAS as capabilities
# Seccomp: 0
docker run --rm --privileged alpine sh -c 'ls /dev | wc -l'
# 169 devices do host (contra 15 num container normal)
```

`--privileged` desliga seccomp, AppArmor e o filtro de devices e entrega todas as capabilities.
Junto com `--pid=host`, um único comando vira root no host:

```bash
docker run --rm --privileged --pid=host alpine nsenter -t 1 -m -u -n -i sh -c 'hostname; id'
# docker-desktop
# uid=0(root) ...    <- shell de root na VM, fora de qualquer container

docker run --rm --pid=host alpine nsenter -t 1 -m sh -c 'hostname'
# nsenter: setns(): can't reassociate to namespace 'mnt': Operation not permitted
```

Sem `--privileged`, a mesma tentativa falha.
Mesma lógica para montar o socket do Docker (`-v /var/run/docker.sock:/var/run/docker.sock`): quem fala com o daemon pode criar um container privilegiado, então **é root no host**.

### 4. User namespaces: o root de dentro vira ninguém fora

Sem user namespace, o mapeamento de UIDs é identidade:

```bash
docker run --rm alpine cat /proc/self/uid_map
#          0          0 4294967295   <- UID 0 dentro = UID 0 fora
```

Para ativar o remap no daemon (Linux), em `/etc/docker/daemon.json`:

```json
{
  "userns-remap": "default"
}
```

O Docker cria o usuário `dockremap` e as faixas em `/etc/subuid` e `/etc/subgid`.
Depois de reiniciar o daemon, o `uid_map` passa a mostrar `0 100000 65536`.

> Não validado aqui: o daemon do Docker Desktop é gerenciado pela VM.
> Imagens e volumes existentes ficam "invisíveis" após ativar, porque o remap usa um diretório de dados separado.

### 5. Rootless na prática

A instalação do modo rootless é só para Linux (`dockerd-rootless-setuptool.sh install`).
Para ver o resultado aqui mesmo, rodamos um daemon rootless dentro de um container com a imagem oficial `docker:dind-rootless`:

```bash
docker run -d --name rootless --privileged docker:dind-rootless
sleep 10   # espera o daemon subir (veja com: docker logs rootless)

# Quem roda o daemon?
docker exec rootless ps -o user,pid,args | grep -E 'rootlesskit|dockerd' | cut -c1-80
```

```text
rootless     1 rootlesskit --net=slirp4netns --mtu=1500 ...
rootless   140 dockerd --host=unix:///run/user/1000/docker.sock ...
```

```bash
# O daemon se declara rootless
docker exec -e DOCKER_HOST=unix:///run/user/1000/docker.sock rootless \
  docker info --format '{{.SecurityOptions}}'
# [name=seccomp,profile=builtin name=rootless name=cgroupns]

# Dentro do container "aninhado", você é root... de mentira
docker exec -e DOCKER_HOST=unix:///run/user/1000/docker.sock rootless \
  docker run --rm alpine sh -c 'id -u; cat /proc/self/uid_map'
```

```text
0
         0       1000          1    <- root dentro = UID 1000 fora
         1     100000      65536    <- demais UIDs = faixa sem privilégio
```

```bash
docker rm -f rootless
```

> O `--privileged` aqui é só para o laboratório aninhado funcionar.
> Num host Linux com rootless instalado de verdade, nada roda como root.

Limitações do rootless que você precisa conhecer: portas abaixo de 1024 exigem ajuste (`net.ipv4.ip_unprivileged_port_start`), a rede é um pouco mais lenta e alguns drivers de storage e de rede não estão disponíveis.

### 6. AppArmor

O Docker Desktop (macOS/Windows) não tem AppArmor na VM, então esta parte **não foi validada aqui**.
Num Ubuntu ou Debian com Docker Engine:

```bash
docker info --format '{{.SecurityOptions}}'   # deve listar name=apparmor
docker run --rm alpine cat /proc/self/attr/current
# docker-default (enforce)
```

Um perfil próprio que proíbe escrita fora de `/tmp`, salvo em `/etc/apparmor.d/docker-somente-tmp`:

```text
#include <tunables/global>

profile docker-somente-tmp flags=(attach_disconnected,mediate_deleted) {
  #include <abstractions/base>

  network inet tcp,
  network inet udp,

  file,
  deny /** w,
  /tmp/** rw,

  deny mount,
  deny /proc/sys/** w,
  deny /sys/** w,
}
```

```bash
sudo apparmor_parser -r -W /etc/apparmor.d/docker-somente-tmp
docker run --rm --security-opt apparmor=docker-somente-tmp alpine sh -c 'touch /tmp/ok && echo tmp ok; touch /etc/x'
# tmp ok
# touch: /etc/x: Permission denied
```

## Resumo: endurecendo a app do curso

Juntando os módulos 13 e 18, um `docker run` de produção bem defendido fica assim:

```bash
docker run -d --name web -p 8080:3000 \
  --user node \
  --read-only --tmpfs /tmp \
  --cap-drop ALL \
  --security-opt no-new-privileges:true \
  --security-opt seccomp=perfil-sem-chmod.json \
  --memory 256m --pids-limit 100 \
  learn-docker:1.0
```

E, no host, daemon rootless (ou `userns-remap`) com AppArmor ou SELinux ativo.

## Exercício

1. Gere o perfil de produção e prove que ele bloqueia `chmod` **e** continua bloqueando `unshare`.
2. Crie um perfil a partir do padrão que bloqueie a syscall `mkdir` e `mkdirat` e teste com `mkdir /tmp/x`.
   A app do curso continua subindo com ele?
3. Compare o `CapEff` de um container normal, de um com `--cap-drop ALL` e de um `--privileged`.
   Decodifique com `capsh --decode=<valor>` (pacote `libcap` no Alpine).
4. No laboratório rootless, suba a `learn-docker` no daemon aninhado e descubra, pelo `ps` do container `rootless`, com qual usuário o `node` roda.

## Erros comuns

- Escrever um perfil seccomp com `defaultAction: SCMP_ACT_ALLOW` para produção: você perde todas as proteções do padrão.
- Resolver um "Operation not permitted" com `--privileged` ou `seccomp=unconfined`.
  Descubra a syscall ou a capability que falta e libere só ela (`--cap-add`).
- Montar `/var/run/docker.sock` em containers de aplicação: equivale a dar root no host.
- Ativar `userns-remap` em produção sem planejar: imagens e volumes existentes somem da visão do daemon e bind mounts passam a ter problemas de permissão.
- Esquecer que perfis de AppArmor precisam estar carregados **no host** antes do `docker run`.

⬅️ Anterior: [17. Supply chain](17-supply-chain.md) · ➡️ Próximo: [19. Redes a fundo](19-redes-a-fundo.md)
