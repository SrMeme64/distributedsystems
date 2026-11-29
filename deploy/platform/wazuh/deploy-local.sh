#!/usr/bin/env bash
set -euo pipefail

profile="${MINIKUBE_PROFILE:-distributed-local-one-node}"
repository_root="$(git -C "$(dirname "${BASH_SOURCE[0]}")/../../.." rev-parse --show-toplevel)"
secret_directory="$repository_root/deploy/overlays/local/secrets"
secret_file="$secret_directory/wazuh.env"
wazuh_version="v4.14.11"
wazuh_commit="58c44cd3dc5beedc0a535fd0ad6087d02c44809f"

if [[ -n "${MINIKUBE_BIN:-}" ]]; then
  minikube="$MINIKUBE_BIN"
elif command -v minikube >/dev/null 2>&1; then
  minikube="$(command -v minikube)"
else
  minikube="$HOME/.local/bin/minikube"
fi

if [[ ! -x "$minikube" ]]; then
  echo "Minikube not found at $minikube." >&2
  exit 1
fi
if [[ "$(kubectl config current-context)" != "$profile" ]]; then
  echo "Refusing deployment: select the $profile Kubernetes context first." >&2
  exit 1
fi

ready_nodes="$(kubectl get nodes --no-headers | awk '$2 == "Ready" { count++ } END { print count+0 }')"
if [[ "$ready_nodes" != "1" ]]; then
  echo "Refusing deployment: expected one Ready node, found $ready_nodes." >&2
  exit 1
fi

mkdir -p "$secret_directory"
chmod 700 "$secret_directory"
if [[ ! -s "$secret_file" ]]; then
  umask 077
  admin_password="$(openssl rand -hex 24)"
  dashboard_password="$(openssl rand -hex 24)"
  api_password="$(openssl rand -hex 24)"
  authd_password="$(openssl rand -hex 24)"
  cluster_key="$(openssl rand -hex 16)"
  printf '%s\n' \
    "WAZUH_ADMIN_PASSWORD=$admin_password" \
    "WAZUH_DASHBOARD_SERVICE_PASSWORD=$dashboard_password" \
    "WAZUH_API_PASSWORD=$api_password" \
    "WAZUH_AUTHD_PASSWORD=$authd_password" \
    "WAZUH_CLUSTER_KEY=$cluster_key" >"$secret_file"
  chmod 600 "$secret_file"
fi

if kubectl -n wazuh get statefulset wazuh-indexer >/dev/null 2>&1; then
  echo "Found an existing Wazuh installation; preserving its certificates, secrets, and PVCs."
  kubectl -n wazuh patch service dashboard --type=merge \
    -p '{"spec":{"type":"ClusterIP"}}'
  kubectl -n wazuh patch service indexer --type=merge \
    -p '{"spec":{"type":"ClusterIP"}}'
  kubectl -n wazuh patch service wazuh --type=merge \
    -p '{"spec":{"type":"ClusterIP"}}'
  kubectl -n wazuh patch service wazuh-workers --type=merge \
    -p '{"spec":{"type":"ClusterIP"}}'
  kubectl apply -f "$repository_root/deploy/platform/wazuh/agent.yaml"
  kubectl -n wazuh patch statefulset/wazuh-indexer --type=merge \
    -p '{"spec":{"template":{"spec":{"automountServiceAccountToken":false}}}}'
  kubectl -n wazuh rollout status statefulset/wazuh-indexer --timeout=15m
  kubectl -n wazuh patch deployment/wazuh-dashboard --type=merge \
    -p '{"spec":{"template":{"spec":{"automountServiceAccountToken":false}}}}'
  kubectl -n wazuh rollout status deployment/wazuh-dashboard --timeout=15m
  kubectl -n wazuh patch statefulset/wazuh-manager-master --type=merge \
    -p '{"spec":{"template":{"spec":{"automountServiceAccountToken":false}}}}'
  kubectl -n wazuh set resources statefulset/wazuh-manager-master \
    --containers=wazuh-manager --requests=cpu=400m,memory=768Mi \
    --limits=cpu=400m,memory=1Gi
  kubectl -n wazuh rollout status statefulset/wazuh-manager-master --timeout=15m
  kubectl -n wazuh patch statefulset/wazuh-manager-worker --type=merge \
    -p '{"spec":{"template":{"spec":{"automountServiceAccountToken":false}}}}'
  kubectl -n wazuh set resources statefulset/wazuh-manager-worker \
    --containers=wazuh-manager --requests=cpu=400m,memory=768Mi \
    --limits=cpu=400m,memory=1Gi
  kubectl -n wazuh rollout status statefulset/wazuh-manager-worker --timeout=15m
  kubectl -n wazuh rollout status deployment/wazuh-dashboard --timeout=15m
  kubectl -n wazuh rollout status daemonset/wazuh-agent --timeout=10m
  echo "Wazuh local lab is ready. Credentials are stored in $secret_file (mode 0600)."
  echo "Open the dashboard with: kubectl -n wazuh port-forward service/dashboard 8443:443"
  exit 0
fi

working_directory="$(mktemp -d "${TMPDIR:-/tmp}/wazuh-local.XXXXXX")"
cleanup() {
  rm -rf -- "$working_directory"
}
trap cleanup EXIT

upstream_directory="$working_directory/wazuh-kubernetes"
git clone --quiet --depth 1 --branch "$wazuh_version" \
  https://github.com/wazuh/wazuh-kubernetes.git "$upstream_directory"
actual_commit="$(git -C "$upstream_directory" rev-parse HEAD)"
if [[ "$actual_commit" != "$wazuh_commit" ]]; then
  echo "Unexpected Wazuh source revision: $actual_commit" >&2
  exit 1
fi

python3 -W ignore::DeprecationWarning - "$upstream_directory" "$secret_file" <<'PY'
import base64
import crypt
import os
import re
import secrets
import sys
from pathlib import Path

root = Path(sys.argv[1])
secret_path = Path(sys.argv[2])
values = {}
for line in secret_path.read_text(encoding="utf-8").splitlines():
    key, separator, value = line.partition("=")
    if separator:
        values[key] = value

required = {
    "WAZUH_ADMIN_PASSWORD",
    "WAZUH_DASHBOARD_SERVICE_PASSWORD",
    "WAZUH_API_PASSWORD",
    "WAZUH_AUTHD_PASSWORD",
    "WAZUH_CLUSTER_KEY",
}
if not required.issubset(values) or any(
    not re.fullmatch(r"[a-f0-9]{32,48}", values[key]) for key in required
):
    raise SystemExit("The local Wazuh credential file is invalid.")

def replace_secret(filename, key, value):
    path = root / "wazuh" / "secrets" / filename
    content = path.read_text(encoding="utf-8")
    pattern = re.compile(rf"(?m)^  {re.escape(key)}: [^\n]*$")
    replacement = f"  {key}: {base64.b64encode(value.encode()).decode()}"
    content, count = pattern.subn(replacement, content)
    if count != 1:
        raise SystemExit(f"Expected one {key} value in {path}.")
    path.write_text(content, encoding="utf-8")

replace_secret("indexer-cred-secret.yaml", "password", values["WAZUH_ADMIN_PASSWORD"])
replace_secret(
    "dashboard-cred-secret.yaml",
    "password",
    values["WAZUH_DASHBOARD_SERVICE_PASSWORD"],
)
replace_secret("wazuh-api-cred-secret.yaml", "password", values["WAZUH_API_PASSWORD"])
replace_secret("wazuh-authd-pass-secret.yaml", "authd.pass", values["WAZUH_AUTHD_PASSWORD"])
replace_secret("wazuh-cluster-key-secret.yaml", "key", values["WAZUH_CLUSTER_KEY"])

if not hasattr(crypt, "METHOD_BLOWFISH"):
    raise SystemExit("Python bcrypt support is required to secure the Wazuh indexer users.")

internal_users = root / "wazuh/indexer_stack/wazuh-indexer/indexer_conf/internal_users.yml"
content = internal_users.read_text(encoding="utf-8")
passwords = {
    "admin": values["WAZUH_ADMIN_PASSWORD"],
    "kibanaserver": values["WAZUH_DASHBOARD_SERVICE_PASSWORD"],
}
for username in ("kibanaro", "logstash", "readall", "snapshotrestore"):
    passwords[username] = secrets.token_urlsafe(32)

for username, password in passwords.items():
    salt = crypt.mksalt(crypt.METHOD_BLOWFISH, rounds=1 << 12).replace("$2b$", "$2a$")
    password_hash = crypt.crypt(password, salt)
    if not password_hash or not password_hash.startswith("$2a$12$"):
        raise SystemExit("Could not generate an OpenSearch-compatible bcrypt hash.")
    pattern = re.compile(
        rf"(?ms)^({re.escape(username)}:\n)((?:^[ \t].*(?:\n|$))*)"
    )
    match = pattern.search(content)
    if not match:
        raise SystemExit(f"Could not locate Wazuh indexer user {username}.")
    body, count = re.subn(
        r'(?m)^  hash: "[^"]+"$',
        f'  hash: "{password_hash}"',
        match.group(2),
        count=1,
    )
    if count != 1:
        raise SystemExit(f"Could not replace the password for Wazuh user {username}.")
    content = content[: match.start(2)] + body + content[match.end(2) :]
internal_users.write_text(content, encoding="utf-8")

storage_class = root / "envs/local-env/storage-class.yaml"
content = storage_class.read_text(encoding="utf-8")
if content.count("provisioner: microk8s.io/hostpath") != 1:
    raise SystemExit("The pinned Wazuh storage-class patch changed unexpectedly.")
storage_class.write_text(
    content.replace(
        "provisioner: microk8s.io/hostpath",
        "provisioner: k8s.io/minikube-hostpath",
    ),
    encoding="utf-8",
)

def set_cluster_ip(path):
    content = path.read_text(encoding="utf-8")
    type_pattern = re.compile(r"(?m)^  type: [^\n]*$")
    type_matches = list(type_pattern.finditer(content))
    if len(type_matches) > 1:
        raise SystemExit(f"Multiple service types found in {path}.")
    if type_matches:
        content = type_pattern.sub("  type: ClusterIP", content, count=1)
    else:
        content, count = re.subn(r"(?m)^spec:$", "spec:\n  type: ClusterIP", content, count=1)
        if count != 1:
            raise SystemExit(f"Could not set the local service type in {path}.")
    path.write_text(content, encoding="utf-8")

for relative_path in (
    "wazuh/indexer_stack/wazuh-indexer/indexer-svc.yaml",
    "wazuh/indexer_stack/wazuh-dashboard/dashboard-svc.yaml",
    "wazuh/wazuh_managers/wazuh-master-svc.yaml",
    "wazuh/wazuh_managers/wazuh-workers-svc.yaml",
):
    set_cluster_ip(root / relative_path)

manager_resources = (
    "          resources:\n"
    "            limits:\n"
    "              cpu: 400m\n"
    "              memory: 512Mi"
)
local_manager_resources = (
    "          resources:\n"
    "            requests:\n"
    "              cpu: 400m\n"
    "              memory: 768Mi\n"
    "            limits:\n"
    "              cpu: 400m\n"
    "              memory: 1Gi"
)
for filename in ("wazuh-master-sts.yaml", "wazuh-worker-sts.yaml"):
    path = root / "wazuh/wazuh_managers" / filename
    content = path.read_text(encoding="utf-8")
    if content.count(manager_resources) != 1:
        raise SystemExit(f"The expected manager resource limit was not found in {path}.")
    path.write_text(content.replace(manager_resources, local_manager_resources), encoding="utf-8")

def disable_service_account_token(path):
    content = path.read_text(encoding="utf-8")
    if "      automountServiceAccountToken: false\n" in content:
        return
    content, count = re.subn(
        r"(?m)^    spec:$",
        "    spec:\n      automountServiceAccountToken: false",
        content,
        count=1,
    )
    if count != 1:
        raise SystemExit(f"Could not disable the service account token in {path}.")
    path.write_text(content, encoding="utf-8")

for relative_path in (
    "wazuh/indexer_stack/wazuh-indexer/cluster/indexer-sts.yaml",
    "wazuh/indexer_stack/wazuh-dashboard/dashboard-deploy.yaml",
    "wazuh/wazuh_managers/wazuh-master-sts.yaml",
    "wazuh/wazuh_managers/wazuh-worker-sts.yaml",
):
    disable_service_account_token(root / relative_path)

namespace = root / "wazuh/base/wazuh-ns.yaml"
content = namespace.read_text(encoding="utf-8")
needle = "metadata:\n  name: wazuh\n"
replacement = (
    needle
    + "  labels:\n"
    + "    pod-security.kubernetes.io/enforce: baseline\n"
    + "    pod-security.kubernetes.io/audit: restricted\n"
    + "    pod-security.kubernetes.io/warn: restricted\n"
)
if content.count(needle) != 1:
    raise SystemExit("The expected Wazuh namespace manifest changed.")
namespace.write_text(content.replace(needle, replacement), encoding="utf-8")

indexer = root / "wazuh/indexer_stack/wazuh-indexer/cluster/indexer-sts.yaml"
content = indexer.read_text(encoding="utf-8")
start_marker = "        - name: increase-the-vm-max-map-count\n"
start = content.find(start_marker)
end = content.find("      containers:\n", start)
if start < 0 or end < 0:
    raise SystemExit("Could not isolate the privileged indexer sysctl init container.")
indexer.write_text(content[:start] + content[end:], encoding="utf-8")
PY

map_count="$("$minikube" -p "$profile" ssh -- 'cat /proc/sys/vm/max_map_count' 2>/dev/null | tr -d '\r')"
if [[ ! "$map_count" =~ ^[0-9]+$ ]]; then
  echo "Could not read vm.max_map_count from the Minikube node." >&2
  exit 1
fi
if ((map_count < 262144)); then
  "$minikube" -p "$profile" ssh -- \
    "sudo sh -c 'echo 262144 > /proc/sys/vm/max_map_count'"
fi

bash "$upstream_directory/wazuh/certs/indexer_cluster/generate_certs.sh" >/dev/null
openssl req -x509 -batch -nodes -days 365 -newkey rsa:2048 \
  -keyout "$upstream_directory/wazuh/certs/dashboard_http/key.pem" \
  -out "$upstream_directory/wazuh/certs/dashboard_http/cert.pem" \
  -subj "/CN=wazuh-dashboard" >/dev/null 2>&1

kubectl kustomize "$upstream_directory/envs/local-env" >/dev/null
kubectl apply -k "$upstream_directory/envs/local-env"
kubectl -n wazuh rollout status statefulset/wazuh-indexer --timeout=15m
kubectl -n wazuh rollout status statefulset/wazuh-manager-master --timeout=15m
kubectl -n wazuh rollout status statefulset/wazuh-manager-worker --timeout=15m
kubectl -n wazuh rollout status deployment/wazuh-dashboard --timeout=15m
kubectl apply -f "$repository_root/deploy/platform/wazuh/agent.yaml"
kubectl -n wazuh rollout status daemonset/wazuh-agent --timeout=10m

echo "Wazuh local lab is ready. Credentials are stored in $secret_file (mode 0600)."
echo "Open the dashboard with: kubectl -n wazuh port-forward service/dashboard 8443:443"
