# 4. Rodar com port forward

## Definições

**`docker run`**: cria **e** inicia um container a partir de uma imagem.
Se a imagem não existir localmente, faz o `pull` antes.

**Port forward (publicar porta)**: o container tem uma rede isolada.
Para acessar uma porta dele a partir do seu computador, você mapeia uma porta do **host** para uma porta do **container**:

```text
-p 8080:3000
   │    └── porta DENTRO do container (onde a app escuta)
   └─────── porta no HOST (onde você acessa: localhost:8080)
```

Lembre: `EXPOSE` no Dockerfile só documenta.
Quem realmente publica a porta é o `-p`.

## Flags mais usadas

| Flag | O que faz |
|------|-----------|
| `-p HOST:CONTAINER` | Publica uma porta |
| `-d` | Roda em background (detached) |
| `--name` | Dá um nome ao container (senão o Docker inventa um) |
| `-e CHAVE=valor` | Define variável de ambiente |
| `--env-file .env` | Carrega variáveis de um arquivo |
| `--rm` | Remove o container automaticamente quando ele parar |
| `-it` | Modo interativo com terminal (para shells) |
| `--restart unless-stopped` | Reinicia o container se ele cair ou se o Docker reiniciar |
| `--memory 256m --cpus 0.5` | Limita recursos |

## Prática

```bash
cd app
docker build -t learn-docker:1.0 .

# Sobe em background, publicando a porta 3000 do container na 8080 do host
docker run -d --name web -p 8080:3000 learn-docker:1.0

# Teste (ou abra no navegador)
curl localhost:8080
curl localhost:8080      # o contador sobe
curl localhost:8080/health
```

Resposta esperada:

```json
{
  "app": "learn-docker",
  "version": "dev",
  "message": "Olá do container! 🐳",
  "hostname": "954fc8470687",
  "storage": "memory",
  "visits": 2
}
```

O `hostname` é o ID curto do container.

### Ciclo de vida

```bash
docker ps                 # containers rodando (repare no status "healthy")
docker ps -a              # todos, inclusive parados
docker logs web           # logs (stdout/stderr) da app
docker logs -f web        # acompanha em tempo real (Ctrl+C para sair)
docker stop web           # envia SIGTERM e espera a app encerrar
docker start web          # inicia de novo o MESMO container
curl localhost:8080       # visits voltou para 1: o estado em memória se perdeu
docker restart web
docker rm -f web          # para e remove
```

### Variáveis de ambiente

```bash
docker run -d --name web -p 8080:3000 -e APP_NAME=minha-app learn-docker:1.0
curl localhost:8080       # "app": "minha-app"
docker rm -f web
```

### Vários containers da mesma imagem

```bash
docker run -d --name web1 -p 8081:3000 learn-docker:1.0
docker run -d --name web2 -p 8082:3000 learn-docker:1.0
curl localhost:8081       # hostname diferente...
curl localhost:8082       # ...e contador independente
docker rm -f web1 web2
```

### Sobrescrevendo o CMD

```bash
# Tudo que vem depois da imagem substitui o CMD
docker run --rm learn-docker:1.0 node -e "console.log(process.version)"
```

## Exercício

1. Suba a app na porta `9000` do host com `APP_NAME=exercicio`.
2. Acesse cinco vezes, pare com `docker stop`, inicie com `docker start` e explique por que o contador zerou.
3. Tente subir um segundo container na **mesma** porta do host.
   Leia o erro.
4. Limite o container a 128 MB de memória e confira com `docker stats`.

## Erros comuns

- `port is already allocated`: outra coisa já usa aquela porta no host.
  Escolha outra (`-p 8081:3000`) ou descubra quem está usando com `lsof -i :8080`.
- Inverter a ordem do `-p` (`-p 3000:8080`): a app escuta na 3000 de dentro, então o lado direito tem que ser 3000.
- App que escuta só em `127.0.0.1` dentro do container: o port forward não chega nela.
  Dentro do container, a app precisa escutar em `0.0.0.0`.
- `Conflict. The container name "/web" is already in use`: já existe um container com esse nome, mesmo parado.
  Remova com `docker rm web`.

⬅️ Anterior: [3. Build e listar imagens](03-build-e-imagens.md) · ➡️ Próximo: [5. Entrar no container](05-entrar-no-container.md)
