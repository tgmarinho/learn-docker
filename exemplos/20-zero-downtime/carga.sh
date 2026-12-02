#!/usr/bin/env bash
# Gera tráfego contínuo e conta erros.
# Uso: ./carga.sh <url> <segundos>
set -uo pipefail
URL="${1:-http://localhost:8080/}"
DURATION="${2:-30}"
END=$(( $(date +%s) + DURATION ))
TOTAL=0; ERRORS=0
VERSIONS=""

while [ "$(date +%s)" -lt "$END" ]; do
  BODY="$(curl -s -m 5 -w '\n%{http_code}' "$URL")"
  CODE="$(echo "$BODY" | tail -n1)"
  TOTAL=$((TOTAL + 1))
  if [ "$CODE" != 200 ]; then
    ERRORS=$((ERRORS + 1))
    echo "erro: HTTP $CODE"
  else
    VERSIONS="$VERSIONS $(echo "$BODY" | sed -n 's/.*"version": "\(.*\)".*/\1/p')"
  fi
  sleep 0.05
done

echo "requisições=$TOTAL erros=$ERRORS"
echo "respostas por versão:"
echo "$VERSIONS" | tr ' ' '\n' | grep -v '^$' | sort | uniq -c
