# 19. Redes a fundo

No básico você aprendeu a regra prática: containers na mesma rede criada por você se encontram pelo nome.
Aqui vamos abrir a caixa e ver como isso funciona no kernel, quais drivers existem e como diagnosticar qualquer problema de rede.

## Definições

**Network namespace**: cada container tem a sua própria pilha de rede (interfaces, rotas, tabela ARP, portas).
É por isso que dois containers podem escutar na porta 3000 ao mesmo tempo.

**veth pair**: um "cabo virtual" com duas pontas.
Uma ponta fica dentro do container (o `eth0` dele) e a outra fica no host, plugada numa bridge.

**Bridge**: um switch virtual no host (Linux).
A rede `bridge` padrão usa a interface `docker0`.
Cada rede que você cria ganha uma bridge própria chamada `br-<id>`.

**NAT (DNAT/SNAT)**: o `-p 8080:3000` vira uma regra de firewall (iptables ou nftables) que reescreve o destino dos pacotes que chegam na porta 8080 do host para `IP-do-container:3000`.
Na saída, o tráfego dos containers é mascarado (SNAT/MASQUERADE) com o IP do host.

**DNS embutido**: em redes criadas por você, o Docker roda um servidor DNS em `127.0.0.11` dentro de cada container.
Ele resolve nomes de containers, nomes de serviços do Compose e aliases.

### Drivers de rede

| Driver | O que faz | Quando usar |
|--------|-----------|-------------|
| `bridge` | Rede privada num único host, com NAT para fora | O padrão para quase tudo |
| `host` | O container usa a pilha de rede do host, sem isolamento nem NAT | Performance máxima de rede ou apps que precisam ver as interfaces do host |
| `none` | Só a interface de loopback | Jobs que não devem ter rede nenhuma |
| `overlay` | Rede virtual entre vários hosts (túnel VXLAN) | Docker Swarm (módulos 21 a 25) |
| `macvlan` | O container ganha um MAC e um IP da sua rede física, como se fosse outra máquina | Integração com redes legadas, appliances |
| `ipvlan` | Parecido com macvlan, mas compartilha o MAC do host | Redes que limitam MACs por porta do switch |

> `macvlan` e `ipvlan` só fazem sentido num Linux de verdade, ligados a uma placa de rede física.
> No Docker Desktop (macOS/Windows), a rede é criada, mas fica presa dentro da VM e não aparece na sua LAN.
> Por isso não há prática deles aqui.

## Prática

### 1. DNS embutido e round-robin com aliases

```bash
docker network create lab

# Duas réplicas atendendo pelo mesmo nome "api"
docker run -d --name api1 --network lab --network-alias api learn-docker:1.0
docker run -d --name api2 --network lab --network-alias api learn-docker:1.0

# netshoot: imagem com todas as ferramentas de rede (dig, curl, tcpdump, nc, iperf...)
docker run --rm --network lab nicolaka/netshoot sh -c '
  grep nameserver /etc/resolv.conf     # 127.0.0.11
  dig +short api                       # dois IPs
  for i in 1 2 3 4 5 6; do curl -s http://api:3000 | grep hostname; done
'
```

O `dig` devolve os dois IPs e os `hostname` se alternam.
É um balanceamento simples por DNS.
Ele não tem health check: se uma réplica travar, o DNS continua entregando o IP dela.
Para isso existe o proxy reverso do [módulo 20](20-deploy-sem-downtime.md).

Compare com a rede `bridge` padrão, que não tem DNS por nome:

```bash
docker run -d --name sem-dns alpine sleep 60
docker run --rm alpine ping -c1 sem-dns     # ping: bad address 'sem-dns'
docker rm -f sem-dns
```

### 2. Por dentro da bridge: veth e DNAT

```bash
docker run -d --name pub --network lab -p 8080:3000 learn-docker:1.0

# O nome da bridge da rede "lab"
BR=br-$(docker network inspect lab -f '{{.Id}}' | cut -c1-12)

# Qual interface do host é a outra ponta do eth0 do container?
IDX=$(docker exec pub cat /sys/class/net/eth0/iflink)
echo "bridge=$BR  índice da veth no host=$IDX"
```

No Linux, rode os comandos abaixo direto no host.
No Docker Desktop, o "host" é uma VM, e você entra na rede dela com um container privilegiado que usa o `nsenter` no PID 1 da VM (só leitura, nada é alterado):

```bash
docker run --rm --privileged --pid=host nicolaka/netshoot nsenter -t 1 -n sh -c "
  ip -br link show master $BR                 # as veths plugadas na bridge
  ip -o link | grep '^$IDX:'                  # a veth do container 'pub'
  iptables -t nat -S DOCKER | grep 8080       # a regra criada pelo -p
"
```

Saída típica:

```text
vethd4c8bcd@if11  UP  ...
525: vethd4c8bcd@if11: ... master br-a3ac4044bd35
-A DOCKER -p tcp -m tcp --dport 8080 -j DNAT --to-destination 10.254.1.4:3000
```

Essa última linha é o port forward inteiro: "o que chegar na porta 8080 vai para `10.254.1.4:3000`".
Em distribuições mais novas, o Docker pode usar nftables no lugar do iptables, com regras equivalentes (`nft list ruleset`).

### 3. Capturando tráfego com tcpdump

`--network container:<nome>` coloca um container novo **dentro do namespace de rede** de outro.
É a técnica padrão para depurar a rede de um container que não tem ferramentas instaladas:

```bash
# Terminal 1: escuta o tráfego HTTP do container api1
docker run --rm -it --network container:api1 nicolaka/netshoot \
  tcpdump -i eth0 -nn -A 'tcp port 3000 and tcp[tcpflags] & tcp-push != 0'

# Terminal 2: gera uma requisição
docker run --rm --network lab alpine wget -qO- http://api1:3000/ > /dev/null
```

No terminal 1 aparecem o `GET / HTTP/1.1` e a resposta JSON em texto puro.
Tráfego entre containers numa bridge não é criptografado.

O mesmo truque serve para qualquer ferramenta:

```bash
docker run --rm --network container:api1 alpine sh -c 'hostname; wget -qO- localhost:3000/health'
```

O `hostname` e o `localhost` são os do `api1`, porque a rede é a mesma.

### 4. Redes `internal` e separação por camada

Uma rede `internal` não tem rota para fora do host.
O laboratório [`exemplos/19-redes/compose.yaml`](../exemplos/19-redes/compose.yaml) monta o padrão clássico:

```text
           frontend (com internet)        backend (internal)
 tools ───────────┐                ┌─────────── db
                  └──── app ───────┘
```

```bash
cd exemplos/19-redes
docker compose up -d --build --wait

curl localhost:8080 | grep storage                      # "postgres": app fala com o db
docker compose exec tools curl -s app:3000/health       # ok: tools e app estão na frontend
docker compose exec tools nc -zv -w 2 db 5432           # falha: "db" nem resolve na frontend
docker compose exec db sh -c 'wget -T 3 -qO- http://example.com || echo "sem internet"'

docker compose down
```

O banco fica inalcançável para qualquer coisa fora da `backend` e não consegue abrir conexões para a internet.
Se um atacante comprometer o `db`, não tem por onde exfiltrar dados.

### 5. Publicar só no loopback

O compose do laboratório publica a app como `127.0.0.1:8080:3000`.

```bash
docker run -d --name local -p 127.0.0.1:8080:3000 learn-docker:1.0
docker port local                                 # 3000/tcp -> 127.0.0.1:8080
curl localhost:8080/health                        # ok
curl -m 3 http://$(ipconfig getifaddr en0):8080/health   # falha: não aparece na LAN (macOS)
docker rm -f local
```

No Linux, use `hostname -I` no lugar do `ipconfig getifaddr en0`.
Use isso para bancos e painéis administrativos em servidores: acesse por túnel SSH, nunca pela internet.

> No Linux, o Docker escreve as regras de NAT **antes** das regras do `ufw`.
> Uma porta publicada como `-p 5432:5432` fica aberta para a internet mesmo com o `ufw` bloqueando.
> Publicar em `127.0.0.1` (ou não publicar) é a proteção que funciona de verdade.

### 6. `none` e `host`

```bash
docker run --rm --network none alpine ip -o -4 addr    # só o "lo"
docker run --rm --network host alpine ip -o -4 addr    # as interfaces do host
```

No Linux, com `--network host` a app escuta direto nas portas do host, sem `-p`.
No Docker Desktop, "host" é a VM: a porta só chega no macOS se você ativar **Settings > Resources > Network > Enable host networking** (Docker Desktop 4.34 ou mais novo).
Sem isso, `docker run --network host -e PORT=4000 ...` sobe, mas `curl localhost:4000` no Mac falha.

### 7. IPv6

```bash
docker network create --ipv6 --subnet fd00:dead:beef::/64 v6
docker run -d --name v6a --network v6 alpine sleep 60
docker run --rm --network v6 alpine ping -6 -c1 v6a     # resolve e responde por IPv6
docker rm -f v6a && docker network rm v6
```

### 8. O erro "all predefined address pools have been fully subnetted"

Por padrão, o Docker reserva para as redes que você cria as faixas `172.17.0.0/16` a `172.31.0.0/16` (uma /16 por rede) e `192.168.0.0/16` fatiada em /20.
Isso dá só **cerca de 30 redes**.
Cada projeto Compose cria pelo menos uma, e elas ficam para trás quando você esquece um `docker compose down`.
Quando acabam:

```text
Error response from daemon: all predefined address pools have been fully subnetted
```

Solução imediata: remover redes sem uso.

```bash
docker network ls
docker network prune      # remove TODAS as redes sem container conectado
```

Solução definitiva: configurar pools maiores e com redes menores no daemon.
Uma rede /24 (254 IPs) sobra para qualquer projeto, e uma faixa /16 fatiada em /24 dá 256 redes.
Veja [`exemplos/19-redes/daemon.json`](../exemplos/19-redes/daemon.json):

```json
{
  "default-address-pools": [
    { "base": "10.200.0.0/16", "size": 24 }
  ]
}
```

- **Linux**: coloque em `/etc/docker/daemon.json` e rode `sudo systemctl restart docker`.
- **Docker Desktop**: **Settings > Docker Engine**, cole a chave no JSON e clique em **Apply & restart**.

Escolha uma faixa que não colida com a sua rede local, VPN ou nuvem.
Redes existentes não mudam: a configuração vale para as redes novas.

Limpeza da prática:

```bash
docker rm -f api1 api2 pub
docker network rm lab
```

## Exercício

1. Suba três réplicas com o alias `api`, rode `dig api` dez vezes e observe a ordem dos IPs.
   Depois pare uma réplica com `docker pause` e veja o que acontece com algumas requisições por nome: é por isso que DNS round-robin não substitui um load balancer.
2. Descubra a veth do host que corresponde a um container e a regra DNAT de uma porta que você publicou.
3. Use `tcpdump` com `--network container:` para ver a query SQL que a app manda para o Postgres no laboratório (dica: capture a porta 5432 no container `app`).
4. No laboratório, prove que `tools` não alcança o `db`.
   Depois conecte `tools` à `backend` com `docker network connect` e prove que agora alcança.
5. Escreva o `daemon.json` com um pool que não colida com a rede da sua casa nem com a VPN da empresa.

## Erros comuns

- Esperar DNS por nome na rede `bridge` padrão.
- Achar que o `ufw` protege portas publicadas pelo Docker no Linux.
- Usar `--network host` no Docker Desktop esperando o mesmo comportamento do Linux.
- Confiar em DNS round-robin como balanceamento com tolerância a falhas.
- Depurar a rede instalando ferramentas dentro do container da app, em vez de usar `--network container:` com o netshoot.
- Pools de rede esgotados por projetos Compose esquecidos rodando ou com redes órfãs.
- Escolher um `default-address-pools` que colide com a VPN e perder acesso a sistemas internos.

⬅️ Anterior: [18. Rootless, seccomp e AppArmor](18-rootless-seccomp-apparmor.md) · ➡️ Próximo: [20. Deploy sem downtime](20-deploy-sem-downtime.md)
