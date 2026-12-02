# 22. Swarm: services e routing mesh

## Definições

**`docker service create`**: o `docker run` do cluster.
Em vez de criar um container numa máquina, você declara um service e o Swarm cria as tasks (containers) nos nós.

**Modo replicated**: você define quantas réplicas quer (`--replicas 3`) e o Swarm distribui entre os nós.
É o padrão.

**Modo global**: exatamente uma task em **cada** nó.
Ideal para agentes de monitoramento, coletores de logs e proxies de borda.

**Routing mesh**: quando um service publica uma porta (`--publish 8080:3000`), **todos** os nós passam a aceitar conexões nessa porta, mesmo os que não rodam nenhuma réplica.
A conexão é balanceada entre as réplicas, onde quer que estejam.
Isso é feito pela rede overlay `ingress`, criada automaticamente pelo Swarm.

**Placement constraints**: regras de onde uma task pode rodar, como `node.role==worker` ou `node.labels.disco==ssd`.

**Availability do nó**:

| Availability | Efeito |
|--------------|--------|
| `active` | Recebe tasks normalmente |
| `pause` | Mantém as tasks atuais, mas não recebe novas |
| `drain` | Remove as tasks e não recebe novas (manutenção) |

## Prática

Com o cluster do módulo 21 rodando e o atalho `alias sw='docker exec -i swarm-manager docker'` criado.

### Criar um service com 3 réplicas

```bash
sw service create --name web --replicas 3 --publish 8080:3000 ghcr.io/tgmarinho/learn-docker:latest

sw service ls
sw service ps web
```

Saída esperada:

```text
NAME      NODE      CURRENT STATE
web.1     manager   Running 7 seconds ago
web.2     worker1   Running 15 seconds ago
web.3     worker2   Running 8 seconds ago
```

Uma réplica em cada nó.

### Routing mesh na prática

```bash
for i in 1 2 3 4 5 6; do curl -s localhost:8080 | grep hostname; done
```

```text
  "hostname": "17fd69cfd559",
  "hostname": "d1b9e64683a7",
  "hostname": "8f5931f75833",
  "hostname": "17fd69cfd559",
  "hostname": "d1b9e64683a7",
  "hostname": "8f5931f75833",
```

Cada requisição caiu numa réplica diferente, em nós diferentes, por uma única porta.
Como cada réplica guarda o contador em memória, o campo `visits` também é independente por réplica.

### Escalar, ver logs e inspecionar

```bash
sw service scale web=5
sw service ps web

sw service logs web            # logs de todas as réplicas, com o nó de cada linha
sw service logs -f --tail 5 web

sw service inspect web --pretty
```

No `inspect`, repare na seção `UpdateConfig`: os padrões são `Parallelism: 1` e `Update order: stop-first`.
Você vai mudar isso no módulo 24.

### Autocura (self-healing)

Apague "na mão" um container do service no worker1, simulando uma falha:

```bash
C=$(docker exec swarm-worker1 docker ps -q --filter name=web | head -1)
docker exec swarm-worker1 docker rm -f $C

sleep 8
sw service ps web
```

```text
web.4     worker1   Running    Starting 3 seconds ago
 \_ web.4 worker1   Shutdown   Failed 8 seconds ago     "task: non-zero exit (137)"
```

O Swarm percebeu que o estado real (4 réplicas) não batia com o desejado (5) e criou uma task nova.

### Modo global

```bash
sw service create --name agente --mode global alpine sleep infinity
sw service ps agente
```

Uma task por nó.
Se você adicionar um quarto nó ao cluster, ele ganha uma task automaticamente.

### Labels de nó e placement constraints

```bash
# Marque o worker2 como "tem SSD"
sw node update --label-add disco=ssd worker2
sw node inspect worker2 --format '{{.Spec.Labels}}'

# Só roda em nós com SSD
sw service create --name cache --replicas 2 --constraint node.labels.disco==ssd alpine sleep infinity
sw service ps cache          # as duas réplicas no worker2

# Só roda em workers (nunca no manager)
sw service create --name so-workers --replicas 2 --constraint node.role==worker alpine sleep infinity
sw service ps so-workers
```

### Manutenção: drenando um nó

```bash
sw node update --availability drain worker1
sw node ls
sw service ps web --filter desired-state=running
```

Todas as tasks do worker1 foram para outros nós.
Agora você poderia atualizar o sistema operacional do worker1 sem afetar a app.

Ao reativar, o Swarm **não** move tasks de volta sozinho:

```bash
sw node update --availability active worker1
sw service ps web --filter desired-state=running   # worker1 continua vazio

# Força a redistribuição recriando as tasks (uma de cada vez)
sw service update --force web
sw service ps web --filter desired-state=running
```

### Limpeza

```bash
sw service rm web agente cache so-workers
```

## Exercício

1. Crie o service `web` com 2 réplicas e confirme com `curl` que as respostas alternam entre os dois hostnames.
2. Escale para 6 e veja como as réplicas se distribuem entre os nós.
3. Coloque o label `zona=a` no manager e no worker1, e crie um service com 4 réplicas que só roda na zona `a`.
4. Drene o worker2 com o service rodando e confirme, com `curl` em loop, que a app não parou de responder.

## Erros comuns

- Achar que `--publish` só funciona no nó onde a réplica está.
  Com o routing mesh, qualquer nó responde.
- Criar uma constraint que nenhum nó satisfaz: as tasks ficam em `Pending` para sempre.
  Veja o motivo com `sw service ps <service> --no-trunc`.
- Esperar que o Swarm rebalanceie sozinho após reativar um nó.
  Use `docker service update --force`.
- Usar `docker rm` para "reiniciar" uma réplica: o Swarm cria outra, mas o jeito certo é `docker service update --force`.

⬅️ Anterior: [21. Conceitos e cluster local](21-swarm-conceitos-e-cluster.md) · ➡️ Próximo: [23. Stacks, secrets e configs](23-swarm-stacks-secrets-configs.md)
