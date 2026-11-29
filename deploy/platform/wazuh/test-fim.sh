#!/usr/bin/env bash
set -euo pipefail

profile="${MINIKUBE_PROFILE:-distributed-local-one-node}"
if [[ "$(kubectl config current-context)" != "$profile" ]]; then
  echo "Select the $profile Kubernetes context before testing Wazuh." >&2
  exit 1
fi

agent_pod="$(kubectl -n wazuh get pods \
  -l app.kubernetes.io/name=wazuh-agent \
  -o jsonpath='{.items[0].metadata.name}')"
if [[ -z "$agent_pod" ]]; then
  echo "No Wazuh agent pod is running." >&2
  exit 1
fi

fixture="local-fim-$(date +%s).txt"
fixture_path="/var/ossec/demo/$fixture"
kubectl -n wazuh exec "$agent_pod" -c wazuh-agent -- \
  sh -c "printf 'initial local FIM fixture\\n' > '$fixture_path'"
sleep 2
kubectl -n wazuh exec "$agent_pod" -c wazuh-agent -- \
  sh -c "printf 'updated local FIM fixture\\n' >> '$fixture_path'"

secret_file="$(git -C "$(dirname "${BASH_SOURCE[0]}")/../../.." rev-parse --show-toplevel)/deploy/overlays/local/secrets/wazuh.env"
if [[ ! -r "$secret_file" ]]; then
  echo "Local Wazuh credentials not found at $secret_file." >&2
  exit 1
fi

temporary_directory="$(mktemp -d)"
port_forward_pid=""
cleanup() {
  if [[ -n "$port_forward_pid" ]]; then
    kill "$port_forward_pid" 2>/dev/null || true
    wait "$port_forward_pid" 2>/dev/null || true
  fi
  rm -f "$temporary_directory/port-forward.log"
  rmdir "$temporary_directory"
}
trap cleanup EXIT

if [[ -n "${WAZUH_API_LOCAL_PORT:-}" ]]; then
  local_port="$WAZUH_API_LOCAL_PORT"
else
  local_port="$(python3 -c 'import socket; sock = socket.socket(); sock.bind(("127.0.0.1", 0)); print(sock.getsockname()[1]); sock.close()')"
fi
kubectl -n wazuh port-forward --address 127.0.0.1 \
  service/wazuh "$local_port:55000" >"$temporary_directory/port-forward.log" 2>&1 &
port_forward_pid=$!

api_ready=false
for attempt in $(seq 1 15); do
  if curl --silent --insecure --max-time 2 \
    "https://127.0.0.1:$local_port/" >/dev/null 2>&1; then
    api_ready=true
    break
  fi
  sleep 1
done
if [[ "$api_ready" != true ]]; then
  cat "$temporary_directory/port-forward.log" >&2
  echo "Wazuh API did not become reachable through the local port-forward." >&2
  exit 1
fi

python3 - "$secret_file" "$fixture_path" "$local_port" <<'PY'
import base64
import json
import ssl
import sys
import time
from pathlib import Path
from urllib.error import URLError
from urllib.request import Request, urlopen

values = dict(
    line.split("=", 1)
    for line in Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
    if "=" in line
)
fixture = sys.argv[2]
base_url = f"https://127.0.0.1:{sys.argv[3]}"
context = ssl._create_unverified_context()
credentials = base64.b64encode(
    f"wazuh-wui:{values['WAZUH_API_PASSWORD']}".encode()
).decode()

def request_text(path, headers=None, method=None):
    request = Request(
        base_url + path,
        headers=headers or {},
        method=method,
    )
    with urlopen(request, context=context, timeout=10) as response:
        return response.read().decode("utf-8")

def request_json(path, headers=None):
    return json.loads(request_text(path, headers))

token = request_text(
    "/security/user/authenticate?raw=true",
    {"Authorization": f"Basic {credentials}"},
    "POST",
).strip().strip('"')
headers = {"Authorization": f"Bearer {token}"}
deadline = time.monotonic() + 180
while time.monotonic() < deadline:
    agents = request_json("/agents?pretty=true", headers)["data"]["affected_items"]
    agent = next(
        (
            item
            for item in agents
            if item.get("name") == "distributed-local-one-node"
            and item.get("status") == "active"
        ),
        None,
    )
    if agent:
        try:
            inventory = request_json(
                f"/syscheck/{agent['id']}?limit=500&pretty=true",
                headers,
            )["data"]["affected_items"]
        except URLError:
            time.sleep(2)
            continue
        if any(item.get("file") == fixture for item in inventory):
            print(f"Wazuh FIM inventory contains the test file {fixture}.")
            break
    time.sleep(2)
else:
    raise SystemExit(
        "Wazuh did not report the test file in FIM inventory within three minutes."
    )
PY
