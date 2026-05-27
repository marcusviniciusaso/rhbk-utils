# role-copy.sh

Script para copiar **client roles** entre realms e/ou instâncias do Red Hat Build of Keycloak (RHBK), incluindo a hierarquia de **Composite Roles**.

## O que o script faz

1. Autentica no(s) servidor(es) RHBK via `kcadm.sh`
2. Exporta todas as roles do client de origem
3. Cria as roles no client de destino (roles já existentes são ignoradas sem sobrescrita)
4. Replica os vínculos de Composite Roles, preservando a hierarquia original

## Pré-requisitos

- **RHBK 26.x** instalado localmente (necessário para o `kcadm.sh`)
- **jq** instalado (`brew install jq` no macOS)
- **bash** (o script usa funcionalidades não disponíveis em `sh`)
- Usuário admin com permissão de leitura no realm de origem e escrita no realm de destino

## Configuração

Edite as variáveis no início do script:

```bash
# ── Origem ──
SRC_SERVER="http://localhost:8080"
SRC_ADMIN_REALM="master"
SRC_ADMIN_USER="admin"
SRC_REALM="realm-origem"
SRC_CLIENT_ID="meu-client"

# ── Destino ──
DST_SERVER=""                   # vazio = mesmo server da origem
DST_ADMIN_REALM="master"
DST_ADMIN_USER="admin"
DST_REALM="realm-destino"
DST_CLIENT_ID="meu-client"
```

| Variável | Descrição |
|---|---|
| `SRC_SERVER` / `DST_SERVER` | URL do servidor RHBK de origem e destino |
| `SRC_ADMIN_REALM` / `DST_ADMIN_REALM` | Realm usado para autenticação admin |
| `SRC_ADMIN_USER` / `DST_ADMIN_USER` | Usuário admin para autenticação |
| `SRC_REALM` / `DST_REALM` | Realm onde o client está configurado |
| `SRC_CLIENT_ID` / `DST_CLIENT_ID` | Client ID (não o UUID) |

> Se `DST_SERVER` estiver vazio ou for igual a `SRC_SERVER`, o script faz apenas um login e trabalha na mesma instância.

## Execução

Defina a variável `RHBK_HOME` apontando para o diretório de instalação do RHBK e execute com `bash`:

```bash
export RHBK_HOME=/caminho/para/rhbk-26.0.17
bash role-copy.sh
```

O script solicitará a senha interativamente. Se origem e destino forem servidores diferentes, serão solicitadas duas senhas.

### Exemplo de saída

```
=== Login no servidor de origem: http://localhost:8080 ===
Enter password: ****

Origem:  http://localhost:8080 | realm=realm-origem | client=meu-client (uuid)
Destino: http://localhost:8080 | realm=realm-destino | client=meu-client (uuid)

=== Passo 1: Criando roles ===
Criando role: ROLE_ADMIN
Criando role: ROLE_USER
  -> Role ROLE_USER já existe ou houve conflito.

=== Passo 2: Aplicando Composite Roles ===
Processando composites de: ROLE_ADMIN
  -> 2 sub-role(s) associada(s) com sucesso.

Concluído.
```

## Observações

- Roles já existentes no destino **não são sobrescritas**. O script reporta o conflito e continua.
- Composite Roles que referenciam realm roles no destino também são resolvidas automaticamente.
- Todos os arquivos temporários são removidos ao final da execução.
