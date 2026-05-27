#!/bin/bash
set -euo pipefail

RHBK_HOME="${RHBK_HOME:-$(cd "$(dirname "$0")/.." && pwd)}"
KCADM="$RHBK_HOME/bin/kcadm.sh"

if [[ ! -x "$KCADM" ]]; then
  echo "kcadm.sh não encontrado em $KCADM"
  echo "Defina RHBK_HOME apontando para o diretório de instalação do RHBK."
  exit 1
fi

# ── Origem ──
SRC_SERVER="http://localhost:8080"
SRC_ADMIN_REALM="master"
SRC_ADMIN_USER="admin"
SRC_REALM="realm-origem"
SRC_CLIENT_ID="client-origem"

# ── Destino (deixe DST_SERVER vazio para usar o mesmo server da origem) ──
DST_SERVER=""
DST_ADMIN_REALM="master"
DST_ADMIN_USER="admin"
DST_REALM="realm-destino"
DST_CLIENT_ID="client-destino"

# ── Resolução de servidor ──
SAME_SERVER=true
if [[ -n "$DST_SERVER" && "$DST_SERVER" != "$SRC_SERVER" ]]; then
  SAME_SERVER=false
else
  DST_SERVER="$SRC_SERVER"
fi

# ── Arquivos temporários ──
TMPFILE=$(mktemp)
COMPOSITES_FILE=$(mktemp)
SRC_CONFIG=$(mktemp)
DST_CONFIG="$SRC_CONFIG"

if [[ "$SAME_SERVER" == false ]]; then
  DST_CONFIG=$(mktemp)
fi

trap 'rm -f "$TMPFILE" "$COMPOSITES_FILE" "$SRC_CONFIG" "$DST_CONFIG" client-roles.json' EXIT

# ── Login na origem ──
echo "=== Login no servidor de origem: $SRC_SERVER ==="
"$KCADM" config credentials \
  --config "$SRC_CONFIG" \
  --server "$SRC_SERVER" \
  --realm "$SRC_ADMIN_REALM" \
  --user "$SRC_ADMIN_USER"

# ── Login no destino (somente se for outro server) ──
if [[ "$SAME_SERVER" == false ]]; then
  echo ""
  echo "=== Login no servidor de destino: $DST_SERVER ==="
  "$KCADM" config credentials \
    --config "$DST_CONFIG" \
    --server "$DST_SERVER" \
    --realm "$DST_ADMIN_REALM" \
    --user "$DST_ADMIN_USER"
fi

# ── Resolução de UUIDs dos clients ──
SRC_CLIENT_UUID=$("$KCADM" get clients --config "$SRC_CONFIG" -r "$SRC_REALM" \
  -q clientId="$SRC_CLIENT_ID" | jq -r '.[0].id')
DST_CLIENT_UUID=$("$KCADM" get clients --config "$DST_CONFIG" -r "$DST_REALM" \
  -q clientId="$DST_CLIENT_ID" | jq -r '.[0].id')

if [[ "$SRC_CLIENT_UUID" == "null" || -z "$SRC_CLIENT_UUID" ]]; then
  echo "Client $SRC_CLIENT_ID não encontrado no realm de origem $SRC_REALM ($SRC_SERVER)"
  exit 1
fi

if [[ "$DST_CLIENT_UUID" == "null" || -z "$DST_CLIENT_UUID" ]]; then
  echo "Client $DST_CLIENT_ID não encontrado no realm de destino $DST_REALM ($DST_SERVER)"
  exit 1
fi

echo ""
echo "Origem:  $SRC_SERVER | realm=$SRC_REALM | client=$SRC_CLIENT_ID ($SRC_CLIENT_UUID)"
echo "Destino: $DST_SERVER | realm=$DST_REALM | client=$DST_CLIENT_ID ($DST_CLIENT_UUID)"

# ── Passo 1: Exportar e criar roles ──
"$KCADM" get "clients/$SRC_CLIENT_UUID/roles" --config "$SRC_CONFIG" -r "$SRC_REALM" > client-roles.json

echo ""
echo "=== Passo 1: Criando roles ==="

jq -c '.[] | {name, description, composite, clientRole}' client-roles.json | while read -r role; do
  ROLE_NAME=$(echo "$role" | jq -r '.name')

  echo "Criando role: $ROLE_NAME"

  echo "$role" > "$TMPFILE"
  "$KCADM" create "clients/$DST_CLIENT_UUID/roles" --config "$DST_CONFIG" \
    -r "$DST_REALM" \
    -f "$TMPFILE" || echo "  -> Role $ROLE_NAME já existe ou houve conflito."
done

# ── Passo 2: Aplicar composite roles ──
echo ""
echo "=== Passo 2: Aplicando Composite Roles ==="

DST_ROLES_JSON=$("$KCADM" get "clients/$DST_CLIENT_UUID/roles" --config "$DST_CONFIG" -r "$DST_REALM")

jq -r '.[] | select(.composite == true) | .name' client-roles.json | while read -r COMPOSITE_NAME; do
  echo "Processando composites de: $COMPOSITE_NAME"

  "$KCADM" get "clients/$SRC_CLIENT_UUID/roles/$COMPOSITE_NAME/composites" \
    --config "$SRC_CONFIG" -r "$SRC_REALM" > "$COMPOSITES_FILE"

  CHILD_COUNT=$(jq length "$COMPOSITES_FILE")
  if [ "$CHILD_COUNT" -eq 0 ]; then
    echo "  -> Nenhuma sub-role encontrada, pulando."
    continue
  fi

  PAYLOAD="[]"
  while read -r CHILD_NAME; do
    CHILD_IS_CLIENT=$(jq -r --arg n "$CHILD_NAME" \
      '.[] | select(.name == $n) | .clientRole' "$COMPOSITES_FILE")

    if [ "$CHILD_IS_CLIENT" = "true" ]; then
      DST_CHILD_ID=$(echo "$DST_ROLES_JSON" | jq -r --arg n "$CHILD_NAME" \
        '.[] | select(.name == $n) | .id')
    else
      DST_CHILD_ID=$("$KCADM" get roles --config "$DST_CONFIG" -r "$DST_REALM" | jq -r --arg n "$CHILD_NAME" \
        '.[] | select(.name == $n) | .id')
    fi

    if [ -z "$DST_CHILD_ID" ] || [ "$DST_CHILD_ID" = "null" ]; then
      echo "  -> AVISO: sub-role '$CHILD_NAME' não encontrada no destino, pulando."
      continue
    fi

    PAYLOAD=$(echo "$PAYLOAD" | jq --arg id "$DST_CHILD_ID" --arg name "$CHILD_NAME" \
      '. + [{"id": $id, "name": $name}]')
  done < <(jq -r '.[].name' "$COMPOSITES_FILE")

  ASSOC_COUNT=$(echo "$PAYLOAD" | jq length)
  if [ "$ASSOC_COUNT" -eq 0 ]; then
    echo "  -> Nenhuma sub-role válida para associar."
    continue
  fi

  echo "$PAYLOAD" > "$TMPFILE"
  "$KCADM" create "clients/$DST_CLIENT_UUID/roles/$COMPOSITE_NAME/composites" \
    --config "$DST_CONFIG" -r "$DST_REALM" \
    -f "$TMPFILE" \
    && echo "  -> $ASSOC_COUNT sub-role(s) associada(s) com sucesso." \
    || echo "  -> Erro ao associar composites de $COMPOSITE_NAME."
done

echo ""
echo "Concluído."