# 8. Deploy

## Definição

Deploy com Docker é, essencialmente: **buildar uma imagem, publicar num registry e fazer um servidor rodar essa imagem**.
O servidor não precisa de Node, npm ou do código-fonte.
Só precisa do Docker e acesso ao registry.

```text
git push ──▶ CI builda a imagem ──▶ push no registry ──▶ servidor faz pull ──▶ container novo no ar
```

## Os três caminhos mais comuns

| Caminho | Exemplos | Quando usar |
|---------|----------|-------------|
| **PaaS** | Railway, Render, Fly.io, Google Cloud Run | Quer subir rápido sem cuidar de servidor |
| **VPS + Docker Compose** | Qualquer VPS (Hetzner, DigitalOcean, Lightsail) | Controle total, custo baixo, projetos pequenos e médios |
| **Orquestrador** | Kubernetes, ECS, Docker Swarm | Muitos serviços, escala horizontal, alta disponibilidade |

Para começar, os dois primeiros resolvem a maioria dos casos.

## Passo 1: CI que publica a imagem

Este repo já tem um workflow em [`.github/workflows/docker-publish.yml`](../.github/workflows/docker-publish.yml).
A cada push na `main` que altera a pasta `app/`, ou a cada tag `v*`, ele:

1. Faz login no GHCR com o `GITHUB_TOKEN` (sem precisar criar segredo).
2. Gera as tags automaticamente (`latest`, `sha-xxxxxxx` e, em tags git, a versão semântica).
3. Builda para `linux/amd64` e `linux/arm64`, usando cache do GitHub Actions.
4. Publica em `ghcr.io/<dono>/<repo>`.

Para lançar uma versão:

```bash
git tag v1.0.0
git push origin v1.0.0
# gera ghcr.io/<dono>/learn-docker:1.0.0, :1.0 e :1
```

Acompanhe na aba **Actions** do repositório.

## Passo 2a: deploy em VPS com Docker Compose

No servidor (com Docker instalado):

```bash
# 1. Leve só o compose de produção para o servidor
scp app/compose.prod.yaml usuario@servidor:~/app/compose.yaml

# 2. No servidor
ssh usuario@servidor
cd ~/app
export POSTGRES_PASSWORD='troque-por-uma-senha-forte'
docker compose pull          # baixa a imagem nova do registry
docker compose up -d --wait  # recria só o que mudou
docker compose ps
```

Para atualizar depois de um novo push na `main`, basta repetir `pull` e `up -d`.

Veja o arquivo [`app/compose.prod.yaml`](../app/compose.prod.yaml).
As diferenças para o de desenvolvimento:

- `image:` aponta para o registry em vez de `build:`.
- A senha do banco vem de variável de ambiente e o Compose falha se ela não existir (`${POSTGRES_PASSWORD:?...}`).
- `restart: always` para voltar sozinho após reboot do servidor.
- A app é publicada na porta 80.

Em produção real, coloque um proxy reverso com HTTPS na frente (Caddy, Traefik ou Nginx) e um firewall liberando só as portas 22, 80 e 443.

> Se a imagem no GHCR for privada, rode `docker login ghcr.io` no servidor com um token de leitura (`read:packages`).

## Passo 2b: deploy em PaaS

A maioria dos PaaS aceita duas formas:

1. **Apontar para o repositório**: a plataforma encontra o `Dockerfile` e builda sozinha.
   Configure o diretório raiz como `app/`.
2. **Apontar para a imagem**: informe `ghcr.io/<dono>/learn-docker:latest`.

Em ambos os casos:

- Defina as variáveis de ambiente (`DATABASE_URL`, `APP_NAME`) no painel.
- Use o banco gerenciado da própria plataforma em vez de rodar Postgres em container.
- A plataforma injeta a variável `PORT`.
  A app do curso já respeita `process.env.PORT`.
- Configure o health check para `/health`.

## Checklist de produção

- [ ] Imagem com tag de versão ou SHA, nunca só `latest`.
- [ ] Segredos via variável de ambiente ou secret manager, nunca dentro da imagem.
- [ ] Container rodando como usuário não-root.
- [ ] Health check configurado.
- [ ] Política de restart (`restart: always` ou equivalente da plataforma).
- [ ] App trata `SIGTERM` para desligar sem derrubar requisições (a app do curso faz isso).
- [ ] Logs no stdout/stderr, não em arquivo dentro do container.
- [ ] Dados em volume ou banco gerenciado, nunca só no container.
- [ ] Backup do volume do banco.
- [ ] Plano de rollback: voltar para a tag anterior e rodar `up -d` de novo.

## Exercício

1. Faça um fork deste repositório, altere a mensagem em `app/src/server.js` e faça push na `main`.
   Veja o workflow publicar a imagem no GHCR do seu usuário.
2. Na sua máquina, simule o servidor: troque a imagem do `compose.prod.yaml` pela do seu fork, troque a porta para `8080:3000` e rode `POSTGRES_PASSWORD=teste docker compose -f compose.prod.yaml up -d --wait`.
3. Crie a tag `v1.0.0` e confirme as tags `1.0.0`, `1.0` e `1` no GHCR.

## Erros comuns

- Buildar no Mac (arm64) e rodar no servidor (amd64) sem build multi-arquitetura: `exec format error`.
- Esquecer o `docker compose pull` e continuar rodando a imagem antiga.
- Expor a porta do banco (`5432`) para a internet.
- Rodar `docker compose down -v` em produção e apagar o banco.

⬅️ Anterior: [7. Registry](07-registry.md) · ➡️ Próximo: [9. Volumes e networks](09-volumes-e-networks.md)
