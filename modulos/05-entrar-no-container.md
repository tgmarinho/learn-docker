# 5. Entrar no container

## Definições

**`docker exec`**: executa um comando **dentro de um container que já está rodando**.
É a forma de "entrar" no container para investigar.

**`docker run -it`**: cria um container **novo** com um terminal interativo.
Útil para explorar uma imagem, não um container existente.

**`docker inspect`**: mostra todos os metadados de um container ou imagem em JSON (rede, IP, volumes, variáveis, health).

**`docker cp`**: copia arquivos entre o host e o container.

## Prática

Suba a app:

```bash
cd app
docker run -d --name web -p 8080:3000 learn-docker:1.0
```

### Abrir um shell dentro do container

```bash
docker exec -it web sh
```

Dentro do container:

```bash
whoami                 # node (não é root, graças ao USER no Dockerfile)
pwd                    # /app (WORKDIR)
ls                     # node_modules  package.json  src
env | grep NODE        # NODE_ENV=production
ps aux                 # o node é o PID 1
wget -qO- localhost:3000/health
exit                   # sai do shell, o container continua rodando
```

> Imagens `alpine` têm `sh`, não `bash`.
> Imagens mínimas (distroless, scratch) não têm shell nenhum.

### Rodar um comando sem abrir shell

```bash
docker exec web cat package.json
docker exec web node -e "console.log(require('os').hostname())"
```

### Entrar como root (só para debug)

```bash
docker exec -it -u root web sh
apk add --no-cache curl   # instala algo temporário para investigar
exit
```

Mudanças feitas dentro do container **somem** quando ele é recriado.
Se você precisou instalar algo, o lugar certo é o Dockerfile.

### Inspecionar

```bash
docker inspect web                                     # tudo
docker inspect web --format '{{.State.Health.Status}}' # healthy?
docker inspect web --format '{{.NetworkSettings.IPAddress}}'
docker inspect web --format '{{json .Config.Env}}'
docker top web                                         # processos do container
docker stats web                                       # CPU/memória em tempo real
```

### Copiar arquivos

```bash
docker cp web:/app/package.json ./package-do-container.json   # container -> host
docker cp ./README.md web:/tmp/README.md                      # host -> container
docker exec web ls /tmp
rm package-do-container.json
```

### Explorar uma imagem sem a app rodando

```bash
# Sobrescreve o CMD para abrir um shell em vez de iniciar a app
docker run --rm -it learn-docker:1.0 sh
```

Limpeza:

```bash
docker rm -f web
```

## Fluxo de debug

Quando um container não se comporta:

1. `docker ps -a`: está rodando? Qual o status e o exit code?
2. `docker logs <nome>`: o que a app escreveu antes de cair?
3. `docker inspect <nome>`: variáveis, portas, health e volumes estão certos?
4. `docker exec -it <nome> sh`: o arquivo está lá? A porta responde de dentro?
5. Se o container cai imediatamente, rode a imagem com shell: `docker run --rm -it <imagem> sh`.

## Exercício

1. Entre no container e descubra qual versão do Node está instalada.
2. Pelo `docker inspect`, descubra o status do health check e o comando (`Cmd`) configurado.
3. Crie um arquivo em `/tmp` dentro do container, remova e recrie o container e verifique se o arquivo ainda existe.
   Por que não existe?

## Erros comuns

- `exec: "bash": executable file not found`: a imagem não tem bash.
  Use `sh`.
- `Container is not running`: o `exec` só funciona em container rodando.
  Veja os logs para entender por que ele parou.
- Corrigir algo "na mão" dentro do container em produção: a correção some no próximo deploy.

⬅️ Anterior: [4. Rodar com port forward](04-run-e-port-forward.md) · ➡️ Próximo: [6. Docker Compose](06-docker-compose.md)
