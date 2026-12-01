# 1. Por que Docker

## O problema

"Na minha máquina funciona."
Toda app depende de um ambiente: versão da linguagem, bibliotecas do sistema, variáveis, banco de dados.
Quando esse ambiente muda entre o seu notebook, o do colega, o CI e o servidor, aparecem bugs que não têm nada a ver com o código.

Docker resolve isso empacotando a app **junto com o ambiente** em uma unidade que roda igual em qualquer lugar.

## Definições

**Imagem**: um pacote imutável e somente leitura com tudo que a app precisa (sistema base, runtime, dependências, código, comando de start).
Pense nela como uma "classe" ou um "molde".

**Container**: uma instância em execução de uma imagem.
É um processo isolado com seu próprio sistema de arquivos, rede e processos.
Pense nele como um "objeto" criado a partir da classe.
Da mesma imagem você cria quantos containers quiser.

**Dockerfile**: a receita, em texto, que descreve como construir uma imagem.

**Registry**: o "GitHub das imagens".
Um servidor onde você publica (`push`) e baixa (`pull`) imagens, como Docker Hub e GitHub Container Registry (GHCR).

**Docker Engine**: o daemon (`dockerd`) que builda imagens e roda containers.
O comando `docker` é só um cliente que conversa com ele.

**Docker Compose**: ferramenta para descrever e subir vários containers juntos (app + banco + cache) com um único arquivo YAML.

## Container vs máquina virtual

| | Máquina virtual | Container |
|---|---|---|
| O que isola | Um sistema operacional inteiro, com kernel próprio | Só o processo, compartilhando o kernel do host |
| Tamanho | GBs | MBs |
| Tempo para subir | Minutos | Segundos ou menos |
| Densidade | Poucas por máquina | Dezenas ou centenas por máquina |
| Isolamento | Mais forte | Bom, mas compartilha o kernel |

Containers usam recursos do kernel Linux (namespaces para isolar e cgroups para limitar CPU e memória).
No macOS e no Windows, o Docker Desktop roda uma VM Linux leve por baixo, de forma transparente.

## Benefícios na prática

- **Reprodutibilidade**: o mesmo artefato roda em dev, CI e produção.
- **Onboarding rápido**: `docker compose up` e o projeto inteiro sobe, com banco e tudo.
- **Isolamento**: Postgres 15 num projeto e Postgres 17 no outro, sem conflito.
- **Deploy padronizado**: qualquer plataforma moderna sabe rodar uma imagem Docker.
- **Descartável**: quebrou? Apaga o container e cria outro em segundos.

## Prática

```bash
# Confira cliente e servidor (daemon)
docker version

# Seu primeiro container: baixa a imagem, cria o container, roda e sai
docker run --rm hello-world

# Um Linux inteiro em segundos, sem instalar nada
docker run --rm -it alpine sh
# dentro do container:
cat /etc/os-release
ps aux        # só os processos do container aparecem
exit
```

Repare que o `ps aux` dentro do container mostra praticamente só o `sh`.
Isso é o isolamento de processos em ação.

## Exercício

1. Rode `docker run --rm python:3.13-alpine python -c "print(2**100)"` sem ter Python instalado.
2. Rode `docker run --rm node:24-alpine node -v` e `docker run --rm node:22-alpine node -v`.
   Duas versões do Node lado a lado, sem conflito.
3. Responda: qual a diferença entre imagem e container?

## Erros comuns

- `Cannot connect to the Docker daemon`: o Docker Desktop não está aberto ou o daemon não está rodando.
- Achar que container é uma VM leve: ele é um **processo** isolado.
  Quando o processo principal termina, o container para.

➡️ Próximo: [2. Dockerfile](02-dockerfile.md)
