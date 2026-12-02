#!/bin/sh
# Gera um perfil seccomp de produção: parte do perfil PADRÃO do Docker
# (allowlist: tudo que não está liberado é bloqueado) e remove as syscalls
# da família chmod da lista de permitidas.
# Requer: curl e jq.
set -eu

curl -fsSL https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json -o default.json

jq '.syscalls |= map(
      if .action == "SCMP_ACT_ALLOW"
      then .names |= map(select(IN("chmod", "fchmod", "fchmodat", "fchmodat2") | not))
      else . end
    )' default.json > perfil-sem-chmod.json

echo "Gerado perfil-sem-chmod.json a partir de default.json"
