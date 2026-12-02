# 20. Deploy sem downtime

No [módulo 8](../basico/08-deploy.md) o deploy era `docker compose pull && docker compose up -d`.
Funciona, mas tem um buraco: entre parar o container antigo e o novo ficar pronto, a app está fora do ar.
Neste módulo você vai medir esse buraco e eliminá-lo, com um laboratório que prova **zero erros** sob carga.

## Definições

### Estratégias de deploy

| Estratégia | Como funciona | Downtime | Custo |
|------------|---------------|----------|-------|
| **Recreate** | Para o antigo, sobe o novo | Sim, segundos | Nenhum extra |
| **Rolling** | Troca as réplicas uma de cada vez | Não, se houver mais de uma réplica e health check | Uma réplica extra durante a troca |
| **Blue-green** | Sobe a versão nova inteira ao lado (green), testa e troca o tráfego de uma vez | Não | O dobro de recursos durante o deploy |
| **Canary** | Manda uma fração do tráfego (ex.: 5%) para a versão nova e aumenta aos poucos | Não | Exige proxy com pesos e boas métricas |

Rolling é o padrão do Swarm e do Kubernetes (módulo 24).
Blue-green é o mais fácil de entender e de fazer com Docker puro, e é o que vamos construir.

### Os ingredientes

**Proxy reverso**: fica na frente da app e decide para qual container mandar cada requisição.
Trocar a versão vira "mudar o destino no proxy", que é instantâneo, em vez de "derrubar e subir container".

**Health check ativo**: o proxy pergunta periodicamente ao `/health` de cada destino e tira da rotação quem não responder 200.

**Liveness vs readiness**:

- **Liveness**: "o processo está vivo ou travou?". Se falhar, o certo é reiniciar.
- **Readiness**: "pode receber tráfego agora?". Se falhar, o certo é tirar da rotação, sem matar.

O `HEALTHCHECK` do Dockerfile só marca o container como `healthy`/`unhealthy`.
O Docker standalone **não reinicia** um container `unhealthy` (o Swarm e o Kubernetes reiniciam).
Quem usa o health check para decidir tráfego é o proxy (readiness) e o nosso script de deploy.

**Graceful shutdown**: ao receber `SIGTERM`, a app para de aceitar conexões novas, termina as que estão em andamento e só então sai.
A app do curso já faz isso (`server.close()` em `src/server.js`).
O `stop_grace_period` diz quanto tempo o Docker espera antes de mandar `SIGKILL` (padrão: 10s).

**Rollback por tag fixa**: como cada versão é uma imagem imutável (`learn-docker:1.0.0`, `:2.0.0`), voltar atrás é só fazer deploy da tag anterior.
Com `latest` você não sabe para onde voltar.

### Banco de dados: migrações compatíveis (expand/contract)

Em blue-green e rolling, **as duas versões rodam ao mesmo tempo** contra o mesmo banco.
Uma migração que renomeia uma coluna quebra a versão antiga no meio do deploy.
A técnica é dividir a mudança em fases, cada uma compatível com a versão anterior:

1. **Expand**: adicione a coluna nova (`full_name`), sem remover a antiga (`name`).
2. **Deploy**: a versão nova escreve nas duas colunas e lê da nova.
3. **Backfill**: copie os dados antigos para a coluna nova.
4. **Contract**: num deploy seguinte, quando nenhuma versão usa mais `name`, remova a coluna.

Regra de bolso: nunca faça, no mesmo deploy, uma mudança de schema e o código que depende **só** dela.

## O laboratório

Os arquivos estão em [`exemplos/20-zero-downtime/`](../exemplos/20-zero-downtime/):

| Arquivo | Papel |
|---------|-------|
| `compose.yaml` | Proxy Caddy + dois slots da app: `blue` e `green` |
| `Caddyfile.template` | Configuração do proxy com health check ativo e retentativas |
| `deploy.sh` | O deploy blue-green: build, sobe a cor ociosa, espera healthy, troca o proxy, desliga a antiga |
| `carga.sh` | Gera tráfego contínuo e conta erros e versões |
| `compose.recreate.yaml` | O contraste: deploy recreate sem proxy |

```text
                      ┌──────────► blue  (1.0.0)  ativo
cliente ──► Caddy :80 ┤
                      └ ─ ─ ─ ─ ─► green (2.0.0)  sobe ao lado, recebe tráfego só depois de healthy
```

Escolhemos o Caddy por ter health check ativo, retentativas e reload gracioso numa configuração de 10 linhas.
O Traefik faz o mesmo e é ótimo quando você quer descobrir os containers por labels.

O coração do `Caddyfile.template`:

```caddyfile
:80 {
	reverse_proxy {
		to {{UPSTREAM}}:3000

		health_uri /health
		health_interval 2s
		health_timeout 1s

		lb_try_duration 5s
		lb_try_interval 250ms
	}
}
```

E o que o `deploy.sh` faz, passo a passo:

1. Builda `learn-docker:<versão>` com `--build-arg APP_VERSION=<versão>`.
2. Sobe a versão nova na cor **ociosa** (`docker compose up -d --no-deps green`), sem tocar na ativa.
3. Espera o container ficar `healthy`.
   Se ficar `unhealthy` ou estourar o tempo, **aborta**: para a cor nova e o proxy nem fica sabendo.
4. Gera o `Caddyfile` apontando para a cor nova e roda `caddy reload`, que é gracioso: requisições em andamento terminam na configuração antiga.
5. Espera 2 segundos e para a cor antiga com `SIGTERM`, respeitando o `stop_grace_period`.

O estado (versão de cada cor e cor ativa) fica num arquivo `.env`, que o Compose lê automaticamente.

## Prática

Use dois terminais, ambos em `exemplos/20-zero-downtime`.

### 1. Primeiro deploy

```bash
cd exemplos/20-zero-downtime
./deploy.sh 1.0.0
curl localhost:8080          # "app": "blue", "version": "1.0.0"
```

### 2. Deploy v1 → v2 sob carga

```bash
# Terminal 1: 35 segundos de tráfego
./carga.sh http://localhost:8080/ 35

# Terminal 2, logo em seguida:
./deploy.sh 2.0.0
```

Resultado do terminal 1 (validado neste laboratório):

```text
requisições=170 erros=0
respostas por versão:
  86 1.0.0
  84 2.0.0
```

A versão mudou no meio do teste e nenhuma requisição falhou.

### 3. Uma release quebrada

`--quebrada` sobe a versão nova com `FAIL_HEALTHCHECK=true`: a app inicia, mas o `/health` responde 500, como uma release com bug de configuração.

```bash
# Terminal 1
./carga.sh http://localhost:8080/ 30

# Terminal 2
./deploy.sh 3.0.0 --quebrada
```

```text
==> 3/4 Esperando blue ficar healthy (até 40s)
!!! blue ficou 'unhealthy'. Deploy ABORTADO: o proxy continua em green.
```

```text
requisições=192 erros=0
respostas por versão:
 192 2.0.0
```

O usuário nem percebeu que houve uma tentativa de deploy.

### 4. Rollback

```bash
./deploy.sh 1.0.0       # volta para a tag anterior, com o mesmo fluxo seguro
curl localhost:8080     # "version": "1.0.0"
```

A imagem `1.0.0` já existe localmente (e no registry, num cenário real), então o rollback levou cerca de 12 segundos, a maior parte esperando o health check.

### 5. O contraste: recreate

```bash
docker compose down

# Terminal 2: sobe a v1 sem proxy, publicada direto na 8081
VERSION=1.0.0 docker compose -f compose.recreate.yaml up -d

# Terminal 1
./carga.sh http://localhost:8081/ 20

# Terminal 2, logo em seguida: troca a imagem, o Compose recria o container
VERSION=2.0.0 docker compose -f compose.recreate.yaml up -d
```

```text
erro: HTTP 000
erro: HTTP 000
...
requisições=81 erros=19
```

Cerca de 4 segundos fora do ar: o tempo de parar o antigo, criar o novo e o Node subir.
Numa app real, com conexão ao banco e cache para aquecer, o buraco é maior.

Limpeza:

```bash
docker compose -f compose.recreate.yaml down
docker compose down
rm -rf .env caddy
```

## Para produção

- Rode o proxy (Caddy ou Traefik) também com HTTPS automático: o Caddy emite certificados Let's Encrypt sozinho quando você troca `:80` pelo domínio.
- Faça o `/health` verificar as dependências críticas (a app do curso testa o banco), mas sem chamar serviços externos lentos.
- Ao receber `SIGTERM`, a app pode começar a responder 503 no `/health` antes de fechar, para o proxy tirá-la da rotação de forma proativa.
- Ajuste o `stop_grace_period` ao tempo da sua requisição mais longa (uploads, relatórios).
- Guarde as versões implantadas (tag e digest) para saber exatamente para onde voltar.
- Quando houver vários servidores, essa orquestração manual vira trabalho do Swarm ou do Kubernetes: rolling update, health check e rollback automático vêm de fábrica (módulo 24).

## Exercício

1. Rode o laboratório completo e reproduza os quatro resultados: v1 → v2 sem erros, release quebrada abortada, rollback e recreate com erros.
2. Mude `stop_grace_period` para `1s` e o `sleep 2` do `deploy.sh` para `0`.
   Rode a carga com `curl` mais pesado (ou várias cargas em paralelo) e veja se aparecem erros.
   Explique por quê.
3. Transforme o blue-green em canary: no `Caddyfile.template`, coloque as duas cores em `to` com `lb_policy weighted_round_robin 9 1` e meça a proporção de versões com o `carga.sh`.
4. Escreva o plano expand/contract para renomear a tabela `visits` para `page_views` sem downtime.

## Erros comuns

- Fazer bind mount de um **arquivo** de configuração e editá-lo com ferramentas que trocam o arquivo (sed, editores): o container continua vendo o arquivo antigo.
  Monte a **pasta**, como o laboratório faz.
- Achar que o `HEALTHCHECK` do Docker reinicia containers doentes: no Docker standalone, ele só muda o status.
- Usar `latest` e não ter para onde voltar no rollback.
- App que ignora `SIGTERM` (ou `CMD` em forma shell): o Docker espera o `stop_grace_period` e mata com `SIGKILL`, cortando requisições.
- Migração destrutiva (renomear ou remover coluna) no mesmo deploy do código novo.
- Health check que só responde "estou vivo" sem verificar se a app consegue atender (banco desconectado, por exemplo).

⬅️ Anterior: [19. Redes a fundo](19-redes-a-fundo.md) · ➡️ Próximo: [21. Swarm: conceitos e cluster](21-swarm-conceitos-e-cluster.md)
