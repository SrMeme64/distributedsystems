#!/usr/bin/env bash
set -euo pipefail

if ! command -v kubectl >/dev/null 2>&1 && [[ -x "$HOME/.local/bin/kubectl" ]]; then
  PATH="$HOME/.local/bin:$PATH"
  export PATH
fi

repository_root="$(git -C "$(dirname "${BASH_SOURCE[0]}")/../.." rev-parse --show-toplevel)"
profile="${MINIKUBE_PROFILE:-distributed-local-one-node}"
namespace="${NAMESPACE:-store}"
remove_legacy_user=false
api_secret="$repository_root/deploy/overlays/local/secrets/api.secret"
runtime_secret="$repository_root/deploy/overlays/local/secrets/mariadb-runtime.secret"
mariadb_secret="$repository_root/deploy/overlays/local/secrets/mariadb.secret"
environment_file="$repository_root/.env.exam"

if [[ "${1:-}" == "--remove-legacy-user" && "$#" -eq 1 ]]; then
  remove_legacy_user=true
elif [[ "$#" -ne 0 ]]; then
  echo "Usage: $0 [--remove-legacy-user]" >&2
  exit 2
fi

if [[ "$(kubectl config current-context)" != "$profile" ]]; then
  echo "Refusing MariaDB permission update: expected context $profile." >&2
  exit 1
fi
if [[ ! -r "$api_secret" || ! -r "$runtime_secret" ||
  ! -r "$mariadb_secret" || ! -r "$environment_file" ]]; then
  echo "Generate local Kubernetes Secrets before bootstrapping the MariaDB runtime user." >&2
  exit 1
fi

kubectl -n "$namespace" wait --for=condition=Ready pod/mariadb-0 --timeout=5m

if [[ "$remove_legacy_user" == true ]]; then
  kubectl -n "$namespace" rollout status deployment/api --timeout=5m
fi

python3 - "$api_secret" "$runtime_secret" "$mariadb_secret" "$environment_file" \
  "$remove_legacy_user" <<'PY' |
  kubectl -n "$namespace" exec -i mariadb-0 -- sh -ec '
    test -n "$MARIADB_ROOT_PASSWORD"
    test -n "$MARIADB_DATABASE"
    MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb \
      --user=root \
      --database="$MARIADB_DATABASE" \
      --batch \
      --skip-column-names
  '
import re
import sys
from pathlib import Path

def read_env(path):
    values = {}
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        key, separator, value = line.partition("=")
        if separator:
            values[key] = value
    return values

api = read_env(sys.argv[1])
runtime = read_env(sys.argv[2])
mariadb = read_env(sys.argv[3])
environment = read_env(sys.argv[4])
database = api.get("DB_NAME", "")
username = runtime.get("DB_USER", "")
password = runtime.get("DB_PASSWORD", "")
legacy_username = environment.get("CATALOG_DB_USER", "")
remove_legacy_user = sys.argv[5] == "true"

if not re.fullmatch(r"[A-Za-z0-9_]+", database):
    raise SystemExit("Local catalog database name has an invalid format.")
if database != mariadb.get("MARIADB_DATABASE"):
    raise SystemExit("Local MariaDB and API database names do not match.")
if username != "store_api_ro":
    raise SystemExit("Local MariaDB runtime username is invalid.")
if not re.fullmatch(r"[A-Za-z0-9_-]{43}", password):
    raise SystemExit("Local MariaDB runtime password is invalid.")
if remove_legacy_user and not re.fullmatch(r"[A-Za-z0-9_]+", legacy_username):
    raise SystemExit("Legacy local catalog database username has an invalid format.")

def quote_literal(value):
    return "'" + value.replace("\\", "\\\\").replace("'", "''") + "'"

account = f"{quote_literal(username)}@'%'"
credential = quote_literal(password)
schema = f"`{database}`"
if remove_legacy_user and legacy_username not in {"root", username}:
    legacy_account = f"{quote_literal(legacy_username)}@'%'"
    print(f"DROP USER IF EXISTS {legacy_account};")
print(f"CREATE USER IF NOT EXISTS {account} IDENTIFIED BY {credential};")
print(f"ALTER USER {account} IDENTIFIED BY {credential};")
print(f"REVOKE ALL PRIVILEGES, GRANT OPTION FROM {account};")
print(f"GRANT SELECT ON {schema}.* TO {account};")
PY

if [[ "$remove_legacy_user" == true ]]; then
  legacy_secrets="$(
    kubectl -n "$namespace" get secrets -o json |
      python3 -c '
import json
import sys

secrets = json.load(sys.stdin).get("items", [])
legacy_keys = {
    "api-secrets-": {"DB_USER", "DB_PASSWORD"},
    "mariadb-secrets-": {"MARIADB_USER", "MARIADB_PASSWORD"},
}
for secret in secrets:
    name = secret.get("metadata", {}).get("name", "")
    data_keys = set(secret.get("data", {}))
    for prefix, keys in legacy_keys.items():
        if name.startswith(prefix) and keys.issubset(data_keys):
            print(name)
            break
'
  )"
  while IFS= read -r secret; do
    [[ -z "$secret" ]] || kubectl -n "$namespace" delete secret "$secret"
  done <<< "$legacy_secrets"
  echo "MariaDB runtime account is restricted to SELECT; legacy credentials were removed if present."
else
  echo "MariaDB runtime account is restricted to SELECT."
fi
