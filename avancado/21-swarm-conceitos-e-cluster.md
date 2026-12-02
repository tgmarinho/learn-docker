# 21. Docker Swarm: conceitos e cluster local

Até aqui, tudo rodou em **uma** máquina.
Quando essa máquina cai, a app cai junto.
Um **orquestrador** resolve isso: você declara "quero 3 réplicas desta imagem" e ele distribui, monitora e recria os containers em um conjunto de máquinas.

O Docker Swarm é o orquestrador que já vem dentro do Docker Engine.

## Definições

**Cluster (swarm)**: um grupo de máquinas com Docker que funcionam como uma só.
Cada máquina é um **nó** (node).

**Manager**: nó que guarda o estado do cluster, recebe os comandos (`docker service`, `docker stack`) e decide onde cada container roda.
Managers também podem rodar containers.

**Worker**: nó que só executa os containers que os managers mandam.

**Raft**: o algoritmo de consenso que os managers usam para concordar sobre o estado do cluster.
Toda mudança (criar um service, escalar, atualizar) precisa ser aprovada pela **maioria** dos managers.

**Quórum**: essa maioria.
Com 3 managers, o quórum é 2.
Com 5, é 3.

| Managers | Quórum | Falhas toleradas |
|----------|--------|------------------|
| 1 | 1 | 0 |
| 3 | 2 | 1 |
| 5 | 3 | 2 |
| 7 | 4 | 3 |

Por isso, use sempre número **ímpar** de managers.
Com 4 managers você tolera a mesma falha que com 3, só que com mais custo.

**Service**: a definição do que você quer rodando: imagem, número de réplicas, portas, variáveis, política de update.
É o equivalente, no Swarm, a um serviço do `compose.yaml`.

**Task**: cada réplica de um service.
Uma task é "um container agendado num nó".
Se o container morre, o Swarm cria uma task nova para voltar ao estado desejado.

**Stack**: um conjunto de services declarados num arquivo no formato do Compose e implantados juntos com `docker stack deploy`.

**Estado desejado (desired state)**: você diz **o que** quer, e o Swarm trabalha continuamente para que a realidade bata com isso.
Esse é o modelo mental de qualquer orquestrador.

## Swarm, Compose ou Kubernetes?

| | Docker Compose | Docker Swarm | Kubernetes |
|---|---|---|---|
| Máquinas | 1 | Várias | Várias |
| Recria containers que caem em outra máquina | Não | Sim | Sim |
| Rolling update com rollback automático | Não | Sim | Rolling update sim, rollback é manual |
| Curva de aprendizado | Baixa | Baixa (mesmo formato do Compose) | Alta |
| Instalação | Vem com o Docker | Vem com o Docker (`docker swarm init`) | Cluster à parte (k3s, EKS, GKE, AKS...) |
| Ecossistema | Dev e servidores pequenos | Pequeno, estável | Enorme, padrão de mercado |

Na prática:

- **Compose** para desenvolvimento e para uma única VPS.
- **Swarm** quando você precisa de alta disponibilidade e várias máquinas, mas quer simplicidade.
  Ele continua mantido e é a base de plataformas como o Dokploy.
- **Kubernetes** quando a empresa já padronizou nele, quando há muitos times e serviços, ou quando você precisa do ecossistema (operators, autoscaling avançado, service mesh).
  É o padrão de mercado, e o [módulo 26](26-ponte-para-kubernetes.md) mostra como o que você aprende aqui se traduz para ele.

Aprender Swarm primeiro é um ótimo caminho: os conceitos (estado desejado, réplicas, rolling update, secrets, health checks) são os mesmos, com bem menos peças.

## O laboratório: um cluster de 3 nós na sua máquina

Você não precisa de 3 servidores.
O script [`exemplos/swarm/cluster.sh`](../exemplos/swarm/cluster.sh) cria 3 containers com a imagem `docker:dind` ("Docker-in-Docker"): cada um roda o seu próprio Docker Engine e faz o papel de uma máquina.

```text
            seu computador
  localhost:8080 / localhost:8000
                 │
          ┌──────▼──────┐
          │   gateway   │  (socat: repassa as conexões para dentro da rede)
          └──────┬──────┘
                 │  rede swarm-lab
   ┌─────────────┼──────────────┐
┌──▼──────┐ ┌────▼────┐ ┌───────▼─┐
│ manager │ │ worker1 │ │ worker2 │   cada um é um Docker Engine completo
└─────────┘ └─────────┘ └─────────┘
```

O que o script faz:

1. Cria a rede `swarm-lab`.
2. Sobe os nós `swarm-manager`, `swarm-worker1` e `swarm-worker2` (containers privilegiados).
3. Sobe o `swarm-gateway`, que liga `localhost:8080` e `localhost:8000` às portas 8080 e 80 do cluster.
4. Roda `docker swarm init` no manager e `docker swarm join` nos workers.
5. Monta a raiz deste repositório em `/lab`, dentro de cada nó, para você usar os arquivos de exemplo.

> **Por que um gateway?**
> No Docker Desktop, uma porta publicada direto num nó chega com um IP de fora da rede do laboratório, e o routing mesh do Swarm não consegue devolver a resposta das réplicas que estão em outros nós.
> O gateway repassa as conexões a partir de dentro da rede, como um load balancer na frente de um cluster real.

> **Atenção, se você já usa Swarm na sua máquina** (por exemplo, com Dokploy): o laboratório não mexe nele.
> Os comandos do curso rodam **dentro** do container `swarm-manager`, nunca no Docker do seu computador.

## Prática

### Subir o cluster

Na raiz do repositório:

```bash
./exemplos/swarm/cluster.sh up
```

Saída esperada (os IDs mudam):

```text
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
mhe71xpnsggdyak8rkgoy1wqt *   manager    Ready     Active         Leader           29.10.1
pj8bu8n8xyvjkonxtyqey2q9h     worker1    Ready     Active                          29.10.1
w7bedzafecmsust6k5vid217b     worker2    Ready     Active                          29.10.1
```

Se aparecer `all predefined address pools have been fully subnetted`, o seu Docker não tem mais faixas de IP livres para criar redes.
Libere redes sem uso com `docker network prune` ou informe uma faixa manualmente:

```bash
SWARM_SUBNET=10.99.0.0/24 ./exemplos/swarm/cluster.sh up
```

Portas ocupadas?
Use `HTTP_PORT=9080 PROXY_PORT=9000 ./exemplos/swarm/cluster.sh up`.

### Conversar com o manager

Todo comando de Swarm roda no manager.
Crie um atalho para esta sessão do terminal:

```bash
alias sw='docker exec -i swarm-manager docker'

sw node ls        # é o mesmo que: docker exec -i swarm-manager docker node ls
sw info | grep -A6 Swarm
```

> O `-i` permite mandar dados pela entrada padrão (`printf ... | sw secret create ...`), o que você vai usar no módulo 23.

### Explorar o cluster

```bash
# Detalhes de um nó
sw node inspect worker1 --pretty

# Os tokens que outras máquinas usam para entrar no cluster
sw swarm join-token worker
sw swarm join-token manager

# Cada nó é um Docker completo: veja os containers do worker1
docker exec swarm-worker1 docker ps
```

### O que aconteceu no `swarm init`

O script rodou, no manager:

```bash
docker swarm init --advertise-addr <ip-do-manager> --default-addr-pool 10.20.0.0/16
```

- `--advertise-addr`: o IP que os outros nós usam para falar com este manager.
- `--default-addr-pool`: a faixa de onde o Swarm tira as subnets das redes overlay, separada da rede do laboratório.

E, em cada worker:

```bash
docker swarm join --token <token-de-worker> <ip-do-manager>:2377
```

Numa infraestrutura real, você roda exatamente esses dois comandos em máquinas diferentes.

### Status e destruição

```bash
./exemplos/swarm/cluster.sh status
./exemplos/swarm/cluster.sh down   # apaga nós, volumes, gateway e rede
```

Para os próximos módulos, deixe o cluster rodando (ou suba de novo com `up`).

## Exercício

1. Suba o cluster e liste os nós.
2. Responda: com 1 manager, o que acontece com o cluster se o manager cair?
   E com 3 managers, se um cair?
3. Descubra, com `sw node inspect`, o endereço IP de cada nó.
4. Rode `docker exec swarm-worker1 docker node ls` e leia o erro.
   Por que um worker não pode listar os nós?

## Erros comuns

- Rodar `docker service ...` no Docker do seu computador em vez de no manager.
  Use sempre o atalho `sw` no laboratório.
- Escolher número par de managers achando que aumenta a tolerância a falhas.
- Achar que o Swarm substitui o Compose em desenvolvimento.
  Para dev, Compose continua sendo a ferramenta certa.
- `This node is not a swarm manager`: o comando foi para um worker ou para um Docker fora do cluster.

⬅️ Anterior: [20. Deploy sem downtime](20-deploy-sem-downtime.md) · ➡️ Próximo: [22. Services e routing mesh](22-swarm-services-e-routing-mesh.md)
