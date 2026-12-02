# 17. Supply chain: scan, SBOM, provenance e assinatura

## O problema

Sua imagem não é só o seu código.
A `learn-docker` tem 8 camadas e mais de 180 pacotes: Alpine, OpenSSL, Node.js, npm e as dependências do `package.json`.
Qualquer um deles pode ter uma vulnerabilidade, e qualquer etapa entre o `git push` e o `docker pull` no servidor pode ser adulterada.

Segurança da cadeia de suprimentos (supply chain) responde a quatro perguntas:

| Pergunta | Ferramenta | Artefato |
|----------|------------|----------|
| Essa imagem tem vulnerabilidades conhecidas? | Trivy, Docker Scout, Grype | Relatório de CVEs |
| O que exatamente tem dentro dela? | Syft, BuildKit | **SBOM** (lista de materiais) |
| Como, onde e a partir de quê ela foi buildada? | BuildKit, GitHub Actions | **Provenance** (atestado SLSA) |
| Foi mesmo o meu CI que publicou essa imagem? | cosign (Sigstore) | **Assinatura** |

## Definições

**CVE**: identificador público de uma vulnerabilidade (ex.: `CVE-2026-107494`).
Cada CVE tem uma severidade (LOW, MEDIUM, HIGH, CRITICAL) e, quando existe, a versão que corrige.

**Scanner de vulnerabilidades**: lê os pacotes instalados na imagem e cruza com bancos de CVEs.
Não executa a imagem.

**SBOM (Software Bill of Materials)**: inventário de todos os componentes da imagem, com nome, versão e licença.
Formatos padrão: **SPDX** e **CycloneDX**.
Quando sai um CVE novo, com o SBOM você responde em segundos "estou afetado?" sem rebuildar nada.

**Provenance**: atestado assinado de **como** a imagem foi produzida: Dockerfile, argumentos de build, imagens base com digest, commit e builder.
Segue o padrão **SLSA** (Supply-chain Levels for Software Artifacts).

**Attestation**: um documento (SBOM, provenance) anexado à imagem no registry, apontando para o digest dela.

**Assinatura de imagem**: prova criptográfica de que um digest foi publicado por quem tem a chave (ou a identidade).
**cosign** é a ferramenta do projeto Sigstore.
No modo **keyless**, não existe chave para guardar: o CI se identifica via OIDC, o **Fulcio** emite um certificado de curta duração e o registro vai para o **Rekor**, um log público de transparência.

**Digest vs tag**: a tag (`:1.2.0`) é um ponteiro que pode ser movido.
O digest (`@sha256:...`) é o hash do conteúdo e nunca muda.
Assinaturas valem para **digests**.

## Prática

> As ferramentas rodam como containers: você não precisa instalar nada além do Docker e do `jq`.

```bash
cd app
docker build --build-arg APP_VERSION=1.2.0 -t learn-docker:1.2.0 .
```

### 1. Scan de vulnerabilidades com Trivy

```bash
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
  aquasec/trivy:0.77.0 image --severity HIGH,CRITICAL --ignore-unfixed learn-docker:1.2.0
```

- `-v /var/run/docker.sock...`: deixa o Trivy ler a imagem do seu Docker local.
- `--ignore-unfixed`: esconde CVEs que ainda não têm correção (você não teria o que fazer com elas).

Resultado real quando este módulo foi escrito (resumido):

```text
learn-docker:1.2.0 (alpine 3.24.4)
libcrypto3  CVE-2026-107494  HIGH  3.5.9-r0 -> 3.5.10-r0
libssl3     CVE-2026-107494  HIGH  3.5.9-r0 -> 3.5.10-r0

Node.js (node-pkg)
tar  CVE-2026-140252  HIGH  7.5.22 -> 8.0.0   usr/local/lib/node_modules/npm/...
```

Dois achados didáticos:

1. **OpenSSL do Alpine desatualizado**: a imagem base `node:24-alpine` foi publicada antes da correção.
   Rebuildar puxando a base nova (`docker build --pull`) ou rodar `apk upgrade --no-cache` no Dockerfile resolve.
2. **O `tar` vulnerável é do npm**, que veio junto na imagem base e **a app nem usa em runtime**.
   Remover o que não é necessário é a correção mais barata (veja o módulo 12, imagens mínimas).

Para usar como portão de qualidade (no CI, por exemplo), use `--exit-code`:

```bash
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
  aquasec/trivy:0.77.0 image --severity CRITICAL --ignore-unfixed --exit-code 1 learn-docker:1.2.0
echo "exit code: $?"   # 0 = passou, 1 = tem CRITICAL com correção
```

### 2. Docker Scout (alternativa integrada)

```bash
docker login                       # o Scout exige uma conta Docker Hub (gratuita)
docker scout quickview learn-docker:1.2.0
docker scout cves learn-docker:1.2.0 --only-fixed
docker scout recommendations learn-docker:1.2.0   # sugere uma imagem base melhor
```

> Não validado neste ambiente, porque exige login no Docker Hub.
> Os comandos são os da documentação oficial.

### 3. SBOM com Syft

```bash
# Tabela no terminal
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
  anchore/syft:v1.57.2 learn-docker:1.2.0 -q -o table | head

# Arquivo CycloneDX para guardar junto com a release
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v "$PWD":/out \
  anchore/syft:v1.57.2 learn-docker:1.2.0 -q -o cyclonedx-json=/out/sbom.cdx.json

# Saiu um CVE novo? Escaneie o SBOM, sem precisar da imagem
docker run --rm -v "$PWD":/out aquasec/trivy:0.77.0 sbom --severity HIGH,CRITICAL /out/sbom.cdx.json
rm sbom.cdx.json
```

> O scan do SBOM pode encontrar menos coisas que o scan da imagem, porque depende do que o gerador conseguiu identificar.
> Ele é ótimo para triagem rápida; o scan da imagem é a referência.

### 4. SBOM e provenance gerados no build (BuildKit)

O BuildKit gera os dois atestados e os publica **junto com a imagem** no registry.
O builder padrão (driver `docker`) não suporta atestados, então criamos um builder `docker-container`.
Para ter onde publicar, usamos um registry local:

```bash
docker run -d --name registry -p 5050:5000 registry:2
docker buildx create --name lab --driver docker-container --driver-opt network=host

docker buildx build --builder lab \
  --sbom=true --provenance=mode=max \
  --build-arg APP_VERSION=1.2.0 \
  -t localhost:5050/learn-docker:1.2.0 --push .
```

Inspecione o que foi publicado:

```bash
# O "índice" tem a imagem e um manifest de atestados (plataforma unknown/unknown)
docker buildx imagetools inspect localhost:5050/learn-docker:1.2.0

# SBOM: quantos pacotes e quais versões
docker buildx imagetools inspect localhost:5050/learn-docker:1.2.0 --format '{{json .SBOM}}' \
  | jq -r '.SPDX.packages | length as $n | "pacotes: \($n)", (.[] | select(.name=="pg") | "pg \(.versionInfo)")'

# Provenance: argumentos de build e materiais (imagens base com digest)
docker buildx imagetools inspect localhost:5050/learn-docker:1.2.0 --format '{{json .Provenance}}' \
  | jq '{args: .SLSA.buildDefinition.externalParameters.request.args, materiais: [.SLSA.buildDefinition.resolvedDependencies[].uri]}'
```

```json
{
  "args": { "build-arg:APP_VERSION": "1.2.0", "source": "docker/dockerfile:1" },
  "materiais": [
    "pkg:docker/docker/buildkit-syft-scanner@stable-1?platform=linux%2Farm64",
    "pkg:docker/docker/dockerfile@1",
    "pkg:docker/node@24-alpine?platform=linux%2Farm64"
  ]
}
```

> `mode=max` inclui os argumentos de build no atestado.
> Nunca passe segredos com `--build-arg` (use `--secret`, módulo 11): eles ficariam públicos aqui.

### 5. Assinatura com cosign (chave local)

Para praticar, geramos um par de chaves.
No CI usaremos o modo keyless.

```bash
mkdir -p /tmp/cosign-lab && cd /tmp/cosign-lab
export COSIGN_PASSWORD=curso      # senha da chave privada (só para o laboratório)

# cosign via container, com acesso ao registry local
alias cosign='docker run --rm --network host -e COSIGN_PASSWORD -v "$PWD":/work -w /work ghcr.io/sigstore/cosign/cosign:v3.1.6'

cosign generate-key-pair          # gera cosign.key (privada) e cosign.pub (pública)

# Assine o DIGEST, não a tag
DIGEST=$(docker buildx imagetools inspect localhost:5050/learn-docker:1.2.0 --format '{{json .Manifest}}' | jq -r .digest)
cosign sign --yes --key cosign.key --use-signing-config=false --tlog-upload=false \
  localhost:5050/learn-docker@$DIGEST

# Verifique
cosign verify --key cosign.pub --insecure-ignore-tlog=true localhost:5050/learn-docker:1.2.0
```

- `--tlog-upload=false` e `--insecure-ignore-tlog=true`: não enviam nada para o log público Rekor, já que a imagem só existe na sua máquina.
  Em produção, mantenha o log de transparência ligado.

Agora simule um ataque: alguém publica outra imagem **com a mesma tag**:

```bash
cd -   # volta para app/
docker buildx build --builder lab --build-arg APP_VERSION=adulterada \
  -t localhost:5050/learn-docker:1.2.0 --push .

cd /tmp/cosign-lab
cosign verify --key cosign.pub --insecure-ignore-tlog=true localhost:5050/learn-docker:1.2.0
# Error: no signatures found
```

A tag aponta para um digest novo, que ninguém assinou.
Um servidor que só roda imagens verificadas recusaria esse deploy.

Limpeza:

```bash
unalias cosign
cd - && rm -rf /tmp/cosign-lab
docker rm -f registry
docker buildx rm lab
```

### 6. Tudo isso no CI

O workflow [`.github/workflows/docker-publish.yml`](../.github/workflows/docker-publish.yml) deste repo faz a cadeia completa a cada push:

```text
build amd64 local ─▶ Trivy (relatório HIGH/CRITICAL) ─▶ Trivy (bloqueia CRITICAL com correção)
      ─▶ build multi-arch + push com SBOM e provenance ─▶ cosign sign keyless do digest
```

Os trechos que importam:

```yaml
permissions:
  contents: read
  packages: write
  id-token: write          # permite pedir o token OIDC usado pelo cosign keyless

# ...
- uses: docker/build-push-action@c3c9e263c25d99ce0380d002d59b67737d91b0dc # v7.4.0
  with:
    sbom: true
    provenance: mode=max

- run: cosign sign --yes "${REGISTRY}/${IMAGE_NAME}@${DIGEST}"
```

Repare também que as actions estão fixadas por **SHA de commit**, com a versão em comentário.
Uma tag como `@v7` pode ser movida por quem controla o repositório da action (ou por quem invadir esse repositório).
Um SHA não pode.
É a mesma lógica de digest vs tag, aplicada ao CI.

Para verificar a assinatura de uma imagem publicada pelo CI deste repo (keyless, sem chave):

```bash
docker run --rm ghcr.io/sigstore/cosign/cosign:v3.1.6 verify \
  --certificate-identity-regexp '^https://github.com/tgmarinho/learn-docker/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  ghcr.io/tgmarinho/learn-docker:latest
```

A verificação confirma que a imagem foi assinada por um workflow **deste repositório**, rodando no GitHub Actions.

## Exercício

1. Rode o Trivy na `learn-docker` e corrija os achados do Alpine adicionando `RUN apk upgrade --no-cache` no estágio final do Dockerfile.
   Escaneie de novo e compare.
2. Gere o SBOM em SPDX e em CycloneDX e descubra qual versão do `pg` está na imagem usando só o `jq`.
3. Faça o fluxo de assinatura local, adultere a tag e confirme que a verificação falha.
4. Num fork deste repo, faça um push e verifique a assinatura keyless trocando `tgmarinho` pelo seu usuário no `--certificate-identity-regexp`.

## Erros comuns

- Assinar ou fazer deploy pela **tag**: ela pode apontar para outra imagem amanhã.
  Use digest.
- Tratar o scan como evento único.
  CVEs novos aparecem todo dia; escaneie no CI **e** periodicamente as imagens em produção.
- Quebrar o pipeline por qualquer CVE sem correção.
  Use `--ignore-unfixed` e comece bloqueando só CRITICAL, senão o time desliga o scan.
- Passar segredo em `--build-arg` com provenance `mode=max`: o valor fica gravado no atestado.
- `Attestation is not supported for the docker driver`: o builder padrão não gera atestados.
  Crie um builder `docker-container` ou ative o containerd image store.
- Usar actions de terceiros por tag móvel (`@v1`, `@main`) num pipeline que publica imagens.

⬅️ Anterior: [16. Por dentro do Docker](16-por-dentro-do-docker.md) · ➡️ Próximo: [18. Rootless, seccomp e AppArmor](18-rootless-seccomp-apparmor.md)
