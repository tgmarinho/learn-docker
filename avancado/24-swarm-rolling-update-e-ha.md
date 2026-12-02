# 24. Swarm: rolling update, rollback e alta disponibilidade

## Definições

**Rolling update**: trocar a versão de um service substituindo as réplicas aos poucos, sem derrubar todas de uma vez.

**`update_config`**: como o Swarm faz o rolling update.

| Opção | O que faz | Valor na stack do curso |
|-------|-----------|--------------------------|
| `parallelism` | Quantas réplicas trocar por vez | `1` |
| `delay` | Espera entre um lote e outro | `5s` |
| `order` | `stop-first` (para a antiga e sobe a nova) ou `start-first` (sobe a nova, espera ficar saudável e só então para a antiga) | `start-first` |
| `monitor` | Por quanto tempo observar cada task nova antes de considerá-la ok | `20s` |
| `failure_action` | O que fazer se uma task nova falhar: `pause`, `continue` ou `rollback` | `rollback` |
| `max_failure_ratio` | Fração de falhas tolerada antes de acionar o `failure_action` | `0` (padrão) |

**`rollback_config`**: as mesmas opções, usadas quando o Swarm volta para a versão anterior.

**O healthcheck governa o update**: com `start-first`, uma task nova só substitui a antiga depois que o healthcheck dela passa.
Se ele nunca passar, a task falha e o `failure_action` entra em ação.
Sem healthcheck, o Swarm só sabe que o processo está rodando, não que a app está respondendo.

**Rollback**: voltar o service para a especificação anterior (`PreviousSpec`).
Pode ser automático (`failure_action: rollback`) ou manual (`docker service rollback`).

**Alta disponibilidade**: a capacidade de continuar no ar quando algo falha.
No Swarm, isso tem duas camadas: as **tasks** são recriadas em outros nós, e os **managers** mantêm o cluster governável enquanto houver quórum.

## Prática

Continue da stack do módulo 23 (`app` rodando com a imagem `127.0.0.1:5000/learn-docker:1`).

### 1. Publicar a versão 2

```bash
docker exec swarm-manager docker build --build-arg APP_VERSION=2 -t 127.0.0.1:5000/learn-docker:2 /lab/app
sw push 127.0.0.1:5000/learn-docker:2
```

### 2. Rolling update com tráfego contínuo

Em **outro terminal**, deixe um loop medindo as respostas:

```bash
while true; do
  curl -s -m 2 -o /dev/null -w '%{http_code} ' localhost:8080
  curl -s -m 2 localhost:8080 | grep -o '"version": "[^"]*"'
  sleep 0.3
done
```

No terminal principal:

```bash
sw service update --image 127.0.0.1:5000/learn-docker:2 app_app
```

Você vê o Swarm trocar uma réplica por vez, e o loop mudar de `"version": "1"` para `"version": "2"` sem nenhum código diferente de `200`.
No teste deste curso foram 154 requisições durante o update, todas com `200`.

```bash
sw service ps app_app
```

```text
app_app.1  127.0.0.1:5000/learn-docker:2  Running   Running 46 seconds ago
 \_ app_app.1  127.0.0.1:5000/learn-docker:1  Shutdown  Shutdown 40 seconds ago
...
```

### 3. Rollback manual

Algo estranho na versão 2?
Volte para a anterior:

```bash
sw service rollback app_app
curl -s localhost:8080 | grep version    # "1"
```

E vá de novo para a 2, para continuar:

```bash
sw service update --image 127.0.0.1:5000/learn-docker:2 app_app
```

### 4. Release quebrada e rollback automático

A variável `FAIL_HEALTHCHECK=true` faz o `/health` da app responder `500`, simulando uma versão que sobe, mas não está saudável.
Mantenha o loop do outro terminal rodando:

```bash
sw service update --detach=false --env-add FAIL_HEALTHCHECK=true app_app
```

O que acontece:

1. O Swarm sobe uma task nova (`start-first`), com a antiga ainda atendendo.
2. O healthcheck da task nova falha durante o `start_period` (60s) e mais 3 tentativas.
3. A task nova é marcada como falha, e o `failure_action: rollback` desfaz o update.

Leva cerca de 1 a 2 minutos, por causa do `start_period` generoso.

```text
rollback: update rolled back due to failure or early termination of task zg6vclb10vwau4baj13jg3ged
verify: Service app_app converged
```

```bash
sw service inspect app_app --format '{{.UpdateStatus.State}} - {{.UpdateStatus.Message}}'
# rollback_completed - rollback completed

sw service inspect app_app --format '{{.Spec.TaskTemplate.ContainerSpec.Env}}'
# sem FAIL_HEALTHCHECK: a especificação voltou
```

No teste deste curso, o loop registrou 356 requisições durante a release quebrada e o rollback, todas com `200`, ainda na versão 2.
A versão quebrada nunca recebeu tráfego, porque nunca ficou saudável.

> **Pegadinha:** depois de um rollback automático, o service fica **sem** especificação anterior.
> Um `docker service rollback` nesse momento responde `service ... does not have a previous spec`.

### 5. Falha de um nó

Veja onde estão as réplicas e derrube um worker de uma vez, como se a máquina tivesse desligado:

```bash
sw service ps app_app --filter desired-state=running --format '{{.Name}} {{.Node}}'

docker stop swarm-worker2

# Em poucos segundos o nó aparece como Down
sw node ls
sw service ps app_app --filter desired-state=running --format '{{.Name}} {{.Node}} {{.CurrentState}}'
```

```text
manager=Ready worker1=Ready worker2=Down
app_app.1 manager Running about a minute ago
app_app.2 manager Running 3 seconds ago
app_app.3 worker1 Running about a minute ago
```

A réplica que estava no worker2 foi recriada em outro nó, e a app continuou respondendo.

Traga o nó de volta:

```bash
docker start swarm-worker2
sw node ls     # worker2 volta como Ready em alguns segundos
```

As réplicas não voltam sozinhas para ele (use `sw service update --force app_app` para redistribuir).

> Se o nó que cair for o do banco (worker1, pela constraint), o banco não tem para onde ir e a app fica fora do ar até o nó voltar.
> Alta disponibilidade de banco exige replicação no próprio banco ou um banco gerenciado, não só o Swarm.

### 6. Managers e quórum

Com 1 manager, perder o manager deixa o cluster sem governo.
Promova os dois workers para ter 3 managers:

```bash
sw node promote worker1 worker2
sw node ls --format '{{.Hostname}} {{.ManagerStatus}}'
```

```text
manager Leader
worker1 Reachable
worker2 Reachable
```

Derrube **um** manager: o cluster continua funcionando, porque 2 de 3 ainda formam quórum.

```bash
docker stop swarm-worker2
sleep 12
sw node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'
sw service scale app_app=3     # comandos continuam funcionando
```

Derrube o **segundo**: sem quórum, o cluster para de aceitar mudanças.

```bash
docker stop swarm-worker1
sleep 20
sw service ls
```

```text
Error response from daemon: rpc error: code = Unknown desc = The swarm does not have a leader. It's possible that too few managers are online. Make sure more than half of the managers are online.
```

Os containers que já existiam continuam rodando (confira com `docker exec swarm-manager docker ps`: o `registry` segue de pé), mas **nada** é recriado nem alterado.
No teste deste curso, o banco estava no worker1: o `/health` da app passou a falhar, a task da app morreu e ninguém a recriou, porque não havia líder para decidir.
É por isso que perder o quórum é tão grave.

Traga os managers de volta e o cluster se recupera sozinho:

```bash
docker start swarm-worker1 swarm-worker2
sw node ls                     # pode levar alguns segundos para responder
sw stack services app          # volta para 3/3
```

Volte ao cluster de 1 manager e 2 workers para os próximos módulos:

```bash
sw node demote worker1 worker2
```

## Exercício

1. Faça o rolling update da versão 1 para a 2 com o loop de `curl` rodando e conte quantas respostas não foram `200`.
2. Mude `order` para `stop-first` no `stack.yaml`, faça o deploy e repita o update.
   O que muda no loop?
3. Mude `failure_action` para `pause`, faça o deploy e repita a release quebrada.
   Em que estado o service fica?
   Como você sai dele?
4. Com 3 managers, derrube só o líder (`swarm-manager`) e descubra, a partir de `docker exec swarm-worker1 docker node ls`, quem virou o novo líder.

## Erros comuns

- Imagem sem healthcheck: o Swarm considera a task nova saudável assim que o processo sobe, e um rollback automático nunca acontece.
- `start_period` curto demais: tasks boas são mortas antes de terminar de iniciar.
  Longo demais: o rollback de uma release quebrada demora a acontecer.
- `order: start-first` com recursos no limite: durante o update existem réplicas a mais, e elas precisam de CPU e memória livres.
- Achar que 2 managers são mais seguros que 1.
  Com 2, perder qualquer um já derruba o quórum.
- Rodar `docker service rollback` logo depois de um rollback automático e receber `does not have a previous spec`.

⬅️ Anterior: [23. Stacks, secrets e configs](23-swarm-stacks-secrets-configs.md) · ➡️ Próximo: [25. Swarm em produção](25-swarm-em-producao.md)
