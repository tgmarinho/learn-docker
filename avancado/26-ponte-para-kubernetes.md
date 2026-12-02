# 26. Ponte para Kubernetes

Kubernetes é o padrão de mercado para orquestração de containers.
A boa notícia: depois do Swarm, você já conhece os conceitos.
Este módulo traduz o que você aprendeu e roda a mesma app num cluster Kubernetes de verdade, dentro de um container.

## Definições

**Cluster Kubernetes**: um **control plane** (API server, scheduler, controllers e o banco etcd) mais os **nós** que rodam os containers.
É a mesma ideia de managers e workers.

**Pod**: a menor unidade do Kubernetes: um ou mais containers que compartilham rede e volumes.
Na prática, quase sempre um container por pod.
É o equivalente à **task** do Swarm.

**Deployment**: declara quantas réplicas de um pod você quer e como atualizá-las.
É o equivalente ao **service** do Swarm (a parte "o que rodar").

**Service (do Kubernetes)**: um nome e um IP estáveis que balanceiam o tráfego entre os pods.
É a parte "como alcançar" do service do Swarm.
Cuidado com o nome igual: um service do Swarm vira **Deployment + Service** no Kubernetes.

**StatefulSet**: como um Deployment, mas para apps com estado: cada réplica tem nome fixo (`db-0`) e disco próprio.

**Probes**: o healthcheck dividido em dois.
A **readinessProbe** decide se o pod recebe tráfego.
A **livenessProbe** decide se o container deve ser reiniciado.

**Manifest**: um arquivo YAML que descreve um objeto do Kubernetes, aplicado com `kubectl apply -f`.

**k3s**: uma distribuição leve e certificada de Kubernetes, que roda até num container.

## Tabela de equivalências

| Compose / Swarm | Kubernetes |
|---|---|
| Nó manager | Control plane |
| Nó worker | Node |
| Task | Pod |
| Service (`docker service create`) | Deployment + Service |
| `deploy.replicas` | `spec.replicas` |
| `deploy.mode: global` | DaemonSet |
| Banco com volume e constraint | StatefulSet + PersistentVolumeClaim |
| Volume nomeado | PersistentVolumeClaim (PVC) |
| `docker secret` | Secret |
| `docker config` | ConfigMap |
| `healthcheck` | `readinessProbe` + `livenessProbe` |
| `update_config` (`parallelism`, `order: start-first`) | `strategy.rollingUpdate` (`maxSurge`, `maxUnavailable`) |
| `failure_action: rollback` | Não existe no Deployment: o rollout para e você roda `kubectl rollout undo` |
| `docker service rollback` | `kubectl rollout undo` |
| `ports: "8080:3000"` + routing mesh | Service `NodePort` ou `LoadBalancer` |
| Traefik com labels | Ingress (ou Gateway API) + Ingress Controller |
| `placement.constraints` | `nodeSelector`, `affinity`, `taints` e `tolerations` |
| `deploy.resources` | `resources.requests` e `resources.limits` |
| Stack (`docker stack deploy -c`) | Conjunto de manifests (`kubectl apply -f`), Helm ou Kustomize |
| Rede overlay | Rede de pods (CNI), plana por padrão |

## Os manifests da app

Os arquivos em [`exemplos/kubernetes/`](../exemplos/kubernetes/) espelham o `exemplos/swarm/stack.yaml`:

- [`postgres.yaml`](../exemplos/kubernetes/postgres.yaml): Secret (senha e string de conexão), ConfigMap (o `init.sql`), Service `db` e StatefulSet com um PVC de 1 GiB.
- [`app.yaml`](../exemplos/kubernetes/app.yaml): Deployment com 3 réplicas, probes, limites, o Secret montado em `/run/secrets/db` (a app lê `DATABASE_URL_FILE`) e um Service `NodePort` na porta 30080.

A estratégia de update da app:

```yaml
strategy:
  type: RollingUpdate
  rollingUpdate:
    maxSurge: 1        # como order: start-first
    maxUnavailable: 0  # nunca fica abaixo de 3 réplicas prontas
```

## Prática: um cluster k3s num container

Na raiz do repositório, suba o k3s.
A porta 30080 (o NodePort da app) fica em `localhost:8081`, e a pasta de manifests é montada em `/lab`:

```bash
docker run -d --name k3s --privileged \
  --tmpfs /run --tmpfs /var/run \
  -p 8081:30080 \
  -v "$(pwd)/exemplos/kubernetes:/lab:ro" \
  rancher/k3s:v1.36.6-k3s1 server --disable traefik --disable metrics-server

# Espere o nó ficar Ready (uns 30 segundos)
docker exec k3s kubectl get nodes
```

> **Disco do Docker quase cheio?**
> O kubelet começa a despejar pods quando o disco passa de 85% a 90% de uso (taint `node.kubernetes.io/disk-pressure`).
> No Docker Desktop isso é comum: confira com `docker system df`.
> Libere espaço ou, só no laboratório, recrie o k3s acrescentando ao fim do comando a flag (com as aspas):
> `'--kubelet-arg=eviction-hard=nodefs.available<1%,imagefs.available<1%'`

Crie um atalho, como fez com o Swarm:

```bash
alias k='docker exec -i k3s kubectl'
k get nodes
```

### Levar as imagens para o cluster

O k3s usa o containerd, não o Docker, então não enxerga as imagens do seu Docker.
Builde as duas versões e importe:

```bash
for v in 1 2; do
  docker build --build-arg APP_VERSION=$v -t learn-docker:$v app
  docker save learn-docker:$v | docker exec -i k3s ctr images import -
done

docker exec k3s crictl images | grep learn-docker
```

Num cluster de verdade, o caminho é o mesmo do Swarm: publicar num registry e apontar o manifest para ele.

### Aplicar os manifests

```bash
k apply -f /lab/postgres.yaml -f /lab/app.yaml

k get pods -w      # Ctrl+C quando os 4 pods estiverem 1/1 Running
k get deploy,statefulset,svc,pvc
```

```text
NAME                   READY   STATUS    RESTARTS      AGE
app-6765d48564-6q68l   1/1     Running   0             102s
app-6765d48564-bv7dp   1/1     Running   1 (22s ago)   102s
app-6765d48564-lr258   1/1     Running   0             102s
db-0                   1/1     Running   0             102s
```

Um pod da app pode reiniciar uma vez no começo: se ele tentar conectar antes de o banco estar pronto, a conexão demora a falhar e a `livenessProbe` o reinicia.
É o Kubernetes fazendo a autocura que você viu no Swarm.

```bash
for i in 1 2 3 4; do curl -s localhost:8081 | grep -E 'version|hostname|visits' | tr -d '\n '; echo; done
```

```text
"version":"1","hostname":"app-6765d48564-bv7dp","visits":1
"version":"1","hostname":"app-6765d48564-6q68l","visits":2
```

No Kubernetes, o `hostname` é o nome do pod.

```bash
# O ConfigMap criou a tabela na inicialização do banco
k exec statefulset/db -- psql -U app -tc 'select * from app_info'

# Escalar
k scale deployment app --replicas=5
k get pods -l app=web
k scale deployment app --replicas=3
```

### Rolling update

Com um loop de `curl` em outro terminal (troque a porta do módulo 24 por 8081):

```bash
k set image deployment/app app=learn-docker:2
k rollout status deployment/app
k rollout history deployment/app
```

No teste deste curso, 172 requisições durante o update, todas respondidas, migrando de `"version": "1"` para `"version": "2"`.

### Release quebrada e rollback

```bash
k set env deployment/app FAIL_HEALTHCHECK=true
k rollout status deployment/app --timeout=75s
```

```text
error: deployment "app" exceeded its progress deadline
```

```bash
k get pods -l app=web
```

```text
app-5f8f69755c-bxcjc   1/1   Running
app-5f8f69755c-h2hss   1/1   Running
app-5f8f69755c-hb8c4   1/1   Running
app-89d85cf9-z6zkh     0/1   Running
```

O pod novo nunca fica pronto (a `readinessProbe` falha), então nunca recebe tráfego.
Com `maxUnavailable: 0`, as 3 réplicas antigas continuam atendendo.

Diferente do Swarm com `failure_action: rollback`, o Kubernetes **não** desfaz sozinho: o rollout fica parado até você agir.

```bash
k rollout undo deployment/app
k rollout status deployment/app
```

No teste deste curso, o loop registrou 229 requisições durante a release quebrada e o rollback, todas respondidas pela versão 2.

> O `kubectl rollout undo` avisa que o objeto foi criado com `kubectl apply`.
> Em times que versionam os manifests no Git, o rollback "de verdade" é reverter o commit e aplicar de novo, para o Git continuar sendo a fonte da verdade (GitOps).

### Limpeza

```bash
k delete -f /lab/app.yaml -f /lab/postgres.yaml
docker rm -fv k3s
docker rmi learn-docker:1 learn-docker:2
```

E o laboratório de Swarm, se ainda estiver rodando:

```bash
./exemplos/swarm/cluster.sh down
```

## Próximos passos em Kubernetes

- **Ingress** ou **Gateway API** com um Ingress Controller (Traefik, NGINX), o equivalente ao Traefik com labels do módulo 25.
- **Helm** ou **Kustomize** para empacotar e parametrizar os manifests por ambiente.
- **HorizontalPodAutoscaler** para escalar por CPU ou métricas customizadas.
- **Namespaces, RBAC e NetworkPolicies** para separar times e restringir tráfego.
- **GitOps** com Argo CD ou Flux.
- **Argo Rollouts** para canary, blue-green e rollback automático por métricas.
- Clusters gerenciados (EKS, GKE, AKS) ou k3s em VPS próprias.

## Exercício

1. Escale a app para 5 réplicas e confirme pelo `hostname` que o Service balanceia entre elas.
2. Apague um pod com `k delete pod <nome>` e veja o Deployment criar outro.
3. Mude `maxUnavailable` para `1` e `maxSurge` para `0`, aplique e repita o rolling update.
   O que muda?
4. Converta o service `agente` (modo global) do módulo 22 num DaemonSet.

## Erros comuns

- Achar que "service" significa a mesma coisa nos dois mundos.
- Esquecer a `readinessProbe`: o pod recebe tráfego antes de estar pronto.
- `livenessProbe` agressiva demais: o Kubernetes reinicia sem parar uma app que só está demorando a iniciar.
- Esperar rollback automático de um Deployment.
- Imagem `latest` com `imagePullPolicy: IfNotPresent`: os nós continuam com a versão antiga em cache.
  Use tags de versão.
- Pods em `Pending` ou `Evicted` com o nó em `DiskPressure`: o disco está quase cheio.
  Veja com `k describe node | grep -A8 Conditions`.
- Conexão com o banco sem timeout: se o primeiro acesso acontece antes de o banco existir, a app fica presa esperando o timeout de TCP do sistema operacional.

## Fim do curso 🎉

Você saiu do "na minha máquina funciona", passou por imagens enxutas e seguras, deploy sem downtime e cadeia de suprimentos, e chegou a um cluster com rolling update, rollback automático e alta disponibilidade, com a ponte pronta para o Kubernetes.

O que fazer agora:

- Coloque uma app sua em produção com o checklist do [módulo 25](25-swarm-em-producao.md).
- Refaça os laboratórios sem olhar os comandos.
- Escolha um dos próximos passos em Kubernetes e aprofunde.

⬅️ Anterior: [25. Swarm em produção](25-swarm-em-producao.md) · 🏠 [Início](../README.md)
