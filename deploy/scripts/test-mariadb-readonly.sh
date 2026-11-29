#!/usr/bin/env bash
set -euo pipefail

if ! command -v kubectl >/dev/null 2>&1 && [[ -x "$HOME/.local/bin/kubectl" ]]; then
  PATH="$HOME/.local/bin:$PATH"
  export PATH
fi

profile="${MINIKUBE_PROFILE:-distributed-local-one-node}"
namespace="${NAMESPACE:-store}"
if [[ "$(kubectl config current-context)" != "$profile" ]]; then
  echo "Refusing MariaDB permission test: expected context $profile." >&2
  exit 1
fi

pod="$(
  kubectl -n "$namespace" get pods \
    -l app.kubernetes.io/name=api \
    --field-selector=status.phase=Running \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' |
    awk '$2 == "True" { print $1; exit }'
)"
if [[ -z "$pod" ]]; then
  echo "No Ready API pod is available to test MariaDB permissions." >&2
  exit 1
fi

kubectl -n "$namespace" exec "$pod" -- node --input-type=module -e '
  import mysql from "mysql2/promise";

  const connection = await mysql.createConnection({
    host: process.env.DB_HOST,
    port: Number(process.env.DB_PORT || 3306),
    database: process.env.DB_NAME,
    user: process.env.DB_USER,
    password: process.env.DB_PASSWORD,
  });

  try {
    const [[result]] = await connection.query(
      "SELECT COUNT(*) AS product_count FROM products",
    );
    if (!Number.isSafeInteger(Number(result.product_count))) {
      throw new Error("Read-only account returned an invalid catalog result.");
    }

    try {
      await connection.query("UPDATE products SET price = price WHERE 1 = 0");
      throw new Error("MariaDB runtime account can update catalog rows.");
    } catch (error) {
      if (error.code !== "ER_TABLEACCESS_DENIED_ERROR") {
        throw error;
      }
    }
  } finally {
    await connection.end();
  }

  console.log("MariaDB runtime account can read products and cannot update them.");
'
