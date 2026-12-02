# 14. Logs e observabilidade

## O problema

Em produção, você não tem um terminal aberto olhando a app.
Quando algo dá errado às 3 da manhã, as únicas testemunhas são os **logs**, as **métricas** e os **eventos**.
E logs sem controle têm um efeito colateral clássico: enchem o disco do servidor e derrubam tudo.

## Definições

**stdout/stderr**: a regra de ouro de containers é a app escrever logs na saída padrão, nunca em arquivos dentro do container.
O Docker captura essa saída e decide o que fazer com ela.

**Log driver**: o mecanismo que o Docker usa para guardar ou enviar os logs.

| Driver | O que faz | `docker logs` funciona? |
|--------|-----------|-------------------------|
| `json-file` | Padrão do Docker Engine. Um arquivo JSON por container no host | Sim |
| `local` | Formato binário compactado, com rotação automática | Sim |
| `journald`, `syslog` | Envia para o sistema de logs do Linux | Depende |
| `fluentd`, `gelf`, `awslogs`, `gcplogs` | Envia para um coletor ou serviço externo | Sim, com cache local (dual logging) |
| `none` | Descarta tudo | Não |

**Rotação**: limitar o tamanho de cada arquivo (`max-size`) e quantos arquivos antigos manter (`max-file`).
O `json-file` **não rotaciona por padrão**: sem configurar, o arquivo cresce para sempre.

**Logs estruturados**: logs em JSON (uma linha por evento, com campos como `level`, `msg`, `status`) em vez de texto livre.
Máquinas conseguem filtrar, agregar e alertar em cima deles.

**Eventos**: o Docker emite um evento para tudo que acontece com containers, imagens, redes e volumes (`start`, `die`, `oom`, `health_status`...).

**Observabilidade**: a capacidade de entender o que está acontecendo por dentro a partir de três sinais: logs, métricas e traces.

## Prática

### 1. Qual driver você está usando?

```bash
docker info --format '{{.LoggingDriver}}'
# json-file (padrão do Docker Engine; o seu pode estar configurado diferente)

docker run -d --name web -p 8080:3000 learn-docker:1.0
docker inspect web --format '{{.HostConfig.LogConfig.Type}} {{.LogPath}}'
# json-file /var/lib/docker/containers/<id>/<id>-json.log
```

No Linux, esse arquivo fica no disco do host.
No Docker Desktop, ele fica dentro da VM Linux.

### 2. Lendo logs como um profissional

```bash
curl -s localhost:8080 > /dev/null

docker logs web                 # tudo
docker logs -t web              # com timestamp de cada linha
docker logs --tail 20 web       # só as últimas 20 linhas
docker logs --since 10m web     # dos últimos 10 minutos (aceita 30s, 2h, ou uma data ISO)
docker logs --since 1h --until 30m web
docker logs -f --tail 0 web     # acompanha só o que chegar daqui pra frente
docker logs web 2>&1 | grep -i erro   # stderr vem junto com o 2>&1
```

### 3. Rotação: o disco agradece

Dois containers gerando log sem parar, um com rotação e outro sem:

```bash
docker run -d --name com-rotacao --log-driver json-file \
  --log-opt max-size=1k --log-opt max-file=3 \
  alpine sh -c 'i=0; while true; do i=$((i+1)); echo "linha $i"; sleep 0.005; done'

docker run -d --name sem-rotacao --log-driver json-file \
  alpine sh -c 'i=0; while true; do i=$((i+1)); echo "linha $i"; sleep 0.005; done'

sleep 5
docker logs com-rotacao | wc -l     # ~30 linhas: só o que cabe em 3 arquivos de 1 KB
docker logs sem-rotacao | wc -l     # ~600 e crescendo para sempre
docker logs --tail 1 com-rotacao    # a numeração mostra que as linhas antigas foram descartadas

docker rm -f com-rotacao sem-rotacao
```

Em produção, valores como `max-size=10m` e `max-file=3` são um bom começo.

### 4. Os drivers local e none

```bash
docker run --rm --log-driver local alpine echo oi
docker run -d --name mudo --log-driver none alpine sh -c 'echo oi; sleep 30'
docker logs mudo
# Error response from daemon: configured logging driver does not support reading
docker rm -f mudo
```

O `local` já rotaciona sozinho (100 MB por container, por padrão) e ocupa menos disco que o `json-file`.

### 5. Padrão para todos os containers: daemon.json

Em vez de lembrar das flags em cada `docker run`, configure o daemon.
No Linux, edite `/etc/docker/daemon.json`.
No Docker Desktop, vá em Settings > Docker Engine.

```json
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
```

Depois, reinicie o Docker (`sudo systemctl restart docker` no Linux, ou o botão "Apply & restart" no Desktop).
A configuração vale só para containers **criados depois** da mudança.

> Este passo não foi executado durante a validação do curso para não alterar o daemon da máquina, mas é a configuração documentada oficialmente.

### 6. No Compose: uma política para todos os serviços

```yaml
x-logging: &logging          # âncora YAML reaproveitada em cada serviço
  driver: json-file
  options:
    max-size: "10m"
    max-file: "3"

services:
  app:
    logging: *logging
```

### 7. Logs estruturados em JSON

```bash
docker run -d --name json-logs node:24-alpine node -e '
const log = (level, msg, extra = {}) =>
  console.log(JSON.stringify({ time: new Date().toISOString(), level, msg, ...extra }));
log("info", "pedido", { path: "/", status: 200, ms: 12 });
log("error", "falha no banco", { code: "ECONNREFUSED" });
log("info", "pedido", { path: "/health", status: 200, ms: 1 });'

# Só os erros
docker logs json-logs | jq -c 'select(.level == "error")'
# {"time":"...","level":"error","msg":"falha no banco","code":"ECONNREFUSED"}

# Uma visão resumida
docker logs json-logs | jq -r '"\(.level)\t\(.msg)"'

docker rm -f json-logs
```

Em apps reais, use uma biblioteca de log estruturado (`pino` no Node, `structlog` no Python, `slog` no Go).

### 8. Eventos do Docker

```bash
# Em um terminal, acompanhe os eventos do container
docker events --filter container=web --format '{{.Type}} {{.Action}}'

# Em outro, reinicie o container
docker restart web
```

Saída:

```text
container kill
container stop
container die
container start
container restart
container exec_create: /bin/sh
container exec_start: /bin/sh
container exec_die
container health_status: healthy
```

Repare que cada execução do `HEALTHCHECK` aparece como um `exec`.
Eventos que valem um alerta: `die` inesperado, `oom` e `health_status: unhealthy`.

### 9. Métricas e health check

```bash
docker stats                    # CPU, memória, rede e disco em tempo real
docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.PIDs}}'

# Histórico do health check: status, falhas seguidas e a saída das últimas execuções
docker inspect --format '{{json .State.Health}}' web | jq '{Status, FailingStreak, ultimo: .Log[-1]}'
```

```json
{
  "Status": "healthy",
  "FailingStreak": 0,
  "ultimo": {
    "ExitCode": 0,
    "Output": "{\n  \"status\": \"ok\"\n}"
  }
}
```

```bash
docker rm -f web
```

### 10. Um painel de logs no navegador com Dozzle

O [Dozzle](https://dozzle.dev) é um visualizador de logs leve: lê os logs pelo socket do Docker e mostra tudo no navegador, em tempo real, sem guardar nada.
O exemplo [`exemplos/14-logs/compose.yaml`](../exemplos/14-logs/compose.yaml) sobe a app, um gerador de tráfego e o Dozzle:

```bash
cd exemplos/14-logs
docker compose up -d --build --wait
```

Abra <http://localhost:8080> e veja os logs do `trafego` e da `app` chegando ao vivo.
Experimente a busca, o filtro por nível e a divisão de tela entre dois containers.

Pontos de atenção no arquivo:

- O socket é montado como `:ro`, porque o Dozzle só precisa ler (lembre do módulo 13: socket do Docker é poder de root).
- `DOZZLE_FILTER` restringe o painel aos containers deste projeto.

```bash
docker compose down
```

### 11. E quando um servidor só não basta?

Quando você tem vários servidores, precisa **centralizar** os logs em um lugar só, com busca, retenção e alertas.
As stacks mais comuns:

- **Grafana Loki** (armazenamento) + **Grafana Alloy** ou **Promtail** (coleta) + **Grafana** (visualização).
- **Vector** ou **Fluent Bit** como coletor leve, enviando para qualquer destino.
- **Elasticsearch/OpenSearch** + **Kibana**.
- Serviços gerenciados: Datadog, Better Stack, Grafana Cloud, CloudWatch.

O padrão é sempre o mesmo: a app escreve JSON no stdout, um coletor lê os logs dos containers e envia para o armazenamento central.
Para métricas, o equivalente é **cAdvisor** + **Prometheus** + **Grafana**.

## Exercício

1. Descubra qual log driver o seu daemon usa e o caminho do arquivo de log de um container.
2. Suba um container que gera logs sem parar com `max-size=1k` e `max-file=2` e prove que a quantidade de linhas guardadas para de crescer.
3. Rode `docker events --filter event=die` em um terminal e, em outro, rode `docker run --rm alpine sh -c 'exit 3'`.
   Qual `exitCode` aparece no evento?
4. Suba o exemplo do Dozzle, rode `docker compose stop app` e observe no painel o que acontece com o `trafego`.

## Erros comuns

- Não configurar rotação e descobrir, meses depois, um arquivo de log de 50 GB enchendo o disco do servidor.
- App que escreve logs em `/var/log/app.log` dentro do container: o `docker logs` fica vazio e o arquivo some quando o container é recriado.
- Usar `--log-driver none` ou um driver remoto sem dual logging e ficar sem `docker logs` justamente na hora do incidente.
- Mudar o `daemon.json` e esperar que os containers antigos passem a usar a nova configuração.
  Eles precisam ser recriados.
- Logar segredos (senhas, tokens, `DATABASE_URL` completa).
  Logs costumam ter muito mais gente com acesso que o banco.

⬅️ Anterior: [13. Segurança em runtime](13-seguranca-em-runtime.md) · ➡️ Próximo: [15. Debug avançado](15-debug-avancado.md)
