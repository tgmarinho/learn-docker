# 25. Swarm em produção

O laboratório roda tudo numa máquina.
Em produção, cada nó é um servidor (VPS ou máquina física), e aparecem novas preocupações: rede entre máquinas, segurança do plano de controle, backup e entrada de tráfego.

## Definições

**Plano de controle (control plane)**: os managers e o Raft, que decidem o que roda onde.
**Plano de dados (data plane)**: os containers servindo tráfego.
Um cluster saudável separa os dois: managers dedicados a governar, workers dedicados a rodar a app.

**Proxy reverso**: o ponto de entrada HTTP(S) do cluster.
Recebe as requisições, termina o HTTPS e encaminha para o service certo com base no domínio ou no caminho.
No Swarm, o mais usado é o Traefik, que descobre os services sozinho pelas labels.

**Autolock**: criptografa as chaves do Raft em disco.
Um manager que reinicia só volta a participar do cluster depois de receber a chave (`docker swarm unlock`).

## Arquitetura recomendada

```text
                 Internet
                    │ 80/443
            ┌───────▼────────┐
            │ DNS / Load     │  (aponta para os workers ou para um LB)
            │ balancer       │
            └───────┬────────┘
       ┌────────────┼────────────┐
  ┌────▼────┐  ┌────▼────┐  ┌────▼────┐
  │ worker1 │  │ worker2 │  │ worker3 │   app, Traefik
  └─────────┘  └─────────┘  └─────────┘
       rede privada (2377, 7946, 4789)
  ┌─────────┐  ┌─────────┐  ┌─────────┐
  │manager1 │  │manager2 │  │manager3 │   só o plano de controle (drain)
  └─────────┘  └─────────┘  └─────────┘
```

- **3 managers** (ou 5 em clusters grandes), em zonas de disponibilidade diferentes se possível.
- Managers com `availability drain`, para que nenhuma carga da app dispute recursos com o Raft.
  Em clusters pequenos (3 máquinas no total), é aceitável os managers também rodarem a app.
- Workers em quantidade suficiente para aguentar a perda de um deles com folga de CPU e memória.

## Rede entre os nós

Libere estas portas **somente na rede privada** entre os nós, nunca para a internet:

| Porta | Protocolo | Uso |
|-------|-----------|-----|
| 2377 | TCP | Comunicação com os managers (join, comandos, Raft) |
| 7946 | TCP e UDP | Descoberta e comunicação entre os nós (gossip) |
| 4789 | UDP | Tráfego das redes overlay (VXLAN) |

Exemplo com `ufw` em cada nó, supondo a rede privada `10.0.0.0/24` (referência, não executado no laboratório):

```bash
sudo ufw allow 22/tcp
sudo ufw allow 80,443/tcp                                   # só nos nós que recebem tráfego
sudo ufw allow from 10.0.0.0/24 to any port 2377 proto tcp
sudo ufw allow from 10.0.0.0/24 to any port 7946
sudo ufw allow from 10.0.0.0/24 to any port 4789 proto udp
sudo ufw enable
```

Ao iniciar o cluster, anuncie o IP **privado**:

```bash
docker swarm init --advertise-addr 10.0.0.11
```

Para tráfego sensível entre nós, as redes overlay podem ser criptografadas (`docker network create --driver overlay --opt encrypted ...`), com algum custo de desempenho.

## Prática no laboratório

Com o cluster do módulo 21 rodando (1 manager, 2 workers) e o atalho `sw`.

### Drenar o manager

```bash
sw node update --availability drain manager
sw node ls
```

Tasks que estavam no manager migram para os workers.
Volte com `--availability active` se quiser continuar usando o manager nos exercícios.

### Rotação de tokens

Um token de join vazado permite que qualquer máquina entre no cluster.
Rotacione periodicamente e sempre que alguém com acesso sair do time:

```bash
sw swarm join-token --rotate worker
sw swarm join-token --rotate manager
```

Nós que já fazem parte do cluster não são afetados.

### Certificados

Toda comunicação entre os nós usa TLS mútuo, com uma CA interna do Swarm, e os certificados dos nós são renovados automaticamente.

```bash
# Validade dos certificados dos nós (padrão: 90 dias)
sw swarm update --cert-expiry 720h
sw info --format '{{.Swarm.Cluster.Spec.CAConfig.NodeCertExpiry}}'

# Gera uma CA nova e reemite todos os certificados (útil se a chave vazar)
sw swarm ca --rotate --detach=false
```

### Autolock

```bash
sw swarm update --autolock=true
# guarde a chave SWMKEY-1-... num cofre de senhas: sem ela, um manager reiniciado não volta
sw swarm unlock-key -q

# Desligar no laboratório, para não precisar destravar a cada restart
sw swarm update --autolock=false
```

### Backup do Raft

O estado do cluster (services, secrets, configs, redes) fica em `/var/lib/docker/swarm` nos managers.
Para um backup consistente, pare o Docker do manager antes de copiar.
Num servidor de verdade seria `sudo systemctl stop docker`; no laboratório, parar o container do nó tem o mesmo efeito:

```bash
docker stop swarm-manager
docker run --rm --volumes-from swarm-manager alpine \
  tar czf - -C /var/lib/docker swarm > swarm-backup.tgz
docker start swarm-manager

tar tzf swarm-backup.tgz | head    # swarm/state.json, swarm/raft/...
sw node ls                          # o cluster volta em alguns segundos
```

> Com autolock ligado, o backup está criptografado e só é útil junto com a chave de unlock.
> Com 3 managers, faça o backup de um manager que não seja o líder, e o cluster continua no ar enquanto isso.

Restaurar (referência, não executado no laboratório): numa máquina nova, pare o Docker, coloque o conteúdo do backup em `/var/lib/docker/swarm`, inicie o Docker e rode `docker swarm init --force-new-cluster`.
O mesmo `--force-new-cluster` é o caminho para recuperar um cluster que perdeu o quórum de vez: ele transforma o manager sobrevivente num cluster novo de um manager só, preservando services e secrets.

### Traefik no Swarm

O arquivo [`exemplos/swarm/traefik.yaml`](../exemplos/swarm/traefik.yaml) sobe o Traefik num manager e uma versão da app com 3 réplicas, roteada pelo domínio `app.localhost`.

O que observar no arquivo:

- O Traefik lê a API do Swarm pelo `docker.sock`, por isso roda num manager.
- `--providers.swarm.exposedByDefault=false`: só services com `traefik.enable=true` são publicados.
- No Swarm, as labels do Traefik ficam em `deploy.labels` (labels do service), não em `labels` (labels do container).
- Traefik e app compartilham a rede overlay `public`, criada fora da stack para que outras stacks também possam usá-la.

```bash
sw network create --driver overlay --attachable public
docker exec -i swarm-manager docker stack deploy --detach=false -c /lab/exemplos/swarm/traefik.yaml proxy

sw stack services proxy
```

O Traefik escuta na porta 80 do cluster, que o laboratório liga a `localhost:8000`:

```bash
for i in 1 2 3; do curl -s -H 'Host: app.localhost' localhost:8000 | grep hostname; done
curl -s -o /dev/null -w '%{http_code}\n' localhost:8000/      # 404: nenhum router para esse Host
```

Abra o painel em `http://localhost:8000/dashboard/` (sem autenticação: só para o laboratório).
Ou liste os routers pela API:

```bash
curl -s localhost:8000/api/http/routers
```

Escale a app e o Traefik descobre as réplicas novas sozinho:

```bash
sw service scale proxy_app=5
for i in 1 2 3 4 5 6; do curl -s -H 'Host: app.localhost' localhost:8000 | grep hostname; done
```

Em produção, acrescente ao Traefik o entrypoint `websecure` (443) com certificados automáticos do Let's Encrypt, redirecionamento de HTTP para HTTPS e autenticação no painel.

Limpeza:

```bash
sw stack rm proxy
sw network rm public
```

## Logs e monitoramento

- `docker service logs` agrega os logs de todas as réplicas, mas busca em cada nó na hora.
  Em produção, envie os logs para um lugar central: configure um log driver (`fluentd`, `gelf`, `awslogs`) ou rode um coletor em modo `global` (Vector, Fluent Bit, Promtail).
- Métricas: rode em modo `global` o node-exporter (máquina) e o cAdvisor (containers), e colete com Prometheus.
  O próprio Docker Engine expõe métricas no formato do Prometheus com a opção `metrics-addr` no `daemon.json`.
- Alerte pelo menos para: nó `Down`, service com réplicas abaixo do desejado, managers sem quórum e disco cheio.
- `docker events --filter type=service` e `--filter type=node` mostram em tempo real o que o cluster está fazendo.

## Checklist de produção

- [ ] Número ímpar de managers (3 ou 5), drenados se houver workers suficientes.
- [ ] Portas 2377, 7946 e 4789 abertas só na rede privada.
- [ ] Imagens num registry acessível por todos os nós, com tags de versão.
- [ ] Healthcheck em todas as imagens e `update_config` com `failure_action: rollback`.
- [ ] `restart_policy: condition: any` nos serviços de longa duração.
- [ ] Limites e reservas de CPU e memória em todos os services.
- [ ] Senhas e chaves só em `docker secret`.
- [ ] Bancos com constraint de nó, volume com backup, ou banco gerenciado.
- [ ] Proxy reverso com HTTPS na frente da app.
- [ ] Backup periódico de `/var/lib/docker/swarm` de um manager, testado.
- [ ] Autolock ligado e chave guardada num cofre.
- [ ] Logs centralizados e alertas configurados.

## Limitações do Swarm e quando migrar

O Swarm cobre muito bem a maioria das apps web, mas tem limites:

- Não tem autoscaling nativo (escala por CPU ou fila precisa de ferramenta externa).
- Volumes são locais ao nó, sem um sistema nativo de armazenamento distribuído.
- Ecossistema pequeno: poucos operators, poucas integrações prontas e menos vagas de emprego.
- Sem controle de acesso por usuário (RBAC) no Docker Engine: quem acessa um manager controla o cluster inteiro.

Considere Kubernetes quando precisar de autoscaling, múltiplos times com permissões diferentes, armazenamento distribuído ou integrações do ecossistema cloud native.
O próximo módulo faz essa ponte.

## Exercício

1. Drene o manager com a stack da app rodando e confirme, com `curl` em loop, que nada parou.
2. Rotacione o token de worker e tente adicionar um nó novo com o token antigo.
   Dica: suba um container `docker:29-dind` na rede `swarm-lab` e rode o `docker swarm join` nele.
3. Faça um backup do Raft, remova um secret com `sw secret rm` (remova antes a stack que o usa) e liste o conteúdo do backup para confirmar que ele ainda tem o estado antigo.
4. Adicione ao `traefik.yaml` uma segunda versão da app com a rota ``Host(`v2.localhost`)`` e teste os dois domínios.

## Erros comuns

- Abrir a porta 2377 para a internet: qualquer um pode tentar entrar no cluster.
- `--advertise-addr` com o IP público: o tráfego interno passa pela internet, mais lento e exposto.
- Colocar as labels do Traefik em `labels:` em vez de `deploy.labels:` no Swarm: o Traefik não enxerga o service.
- Esquecer `--providers.swarm.network` com o service em várias redes: o Traefik tenta falar com a app por uma rede que ele não alcança e responde `502` ou `504`.
- Ligar o autolock e perder a chave.
- Nunca testar a restauração do backup.

⬅️ Anterior: [24. Rolling update, rollback e alta disponibilidade](24-swarm-rolling-update-e-ha.md) · ➡️ Próximo: [26. Ponte para Kubernetes](26-ponte-para-kubernetes.md)
