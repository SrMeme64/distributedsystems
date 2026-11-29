#!/usr/bin/env bash
set -euo pipefail

if ! command -v k3s >/dev/null 2>&1 && [[ -x "$HOME/.local/bin/k3s" ]]; then
  PATH="$HOME/.local/bin:$PATH"
  export PATH
fi

if ! command -v k3s >/dev/null 2>&1; then
  echo "Run this script on the K3s server with k3s installed." >&2
  exit 1
fi

server_node="${K3S_SERVER_NODE:-linux-server}"
agent_node="${K3S_AGENT_NODE:-adriana-win11-wsl}"
server_pod="k3s-podnet-linux"
agent_pod="k3s-podnet-agent"
kubectl=(sudo k3s kubectl)

if [[ ! "$server_node" =~ ^[a-z0-9.-]+$ || ! "$agent_node" =~ ^[a-z0-9.-]+$ ]]; then
  echo "K3s node names must contain only lowercase letters, digits, dots, and hyphens." >&2
  exit 2
fi

cleanup() {
  if ! "${kubectl[@]}" delete pod "$server_pod" "$agent_pod" \
    --ignore-not-found --wait=true >/dev/null; then
    echo "Failed to clean up temporary Pod-network test Pods." >&2
  fi
}
trap cleanup EXIT

"${kubectl[@]}" wait --for=condition=Ready "node/$server_node" "node/$agent_node" --timeout=60s
"${kubectl[@]}" delete pod "$server_pod" "$agent_pod" --ignore-not-found --wait=true >/dev/null

server_overrides="$(printf '{"apiVersion":"v1","spec":{"nodeName":"%s"}}' "$server_node")"
agent_overrides="$(printf '{"apiVersion":"v1","spec":{"nodeName":"%s"}}' "$agent_node")"

"${kubectl[@]}" run "$server_pod" \
  --image=busybox:1.36.1 \
  --restart=Never \
  --overrides="$server_overrides" \
  --command -- sh -c 'mkdir -p /www && printf "linux-server-pod-ok\n" >/www/index.html && httpd -f -p 8080 -h /www'
"${kubectl[@]}" run "$agent_pod" \
  --image=busybox:1.36.1 \
  --restart=Never \
  --overrides="$agent_overrides" \
  --command -- sh -c 'mkdir -p /www && printf "adriana-agent-pod-ok\n" >/www/index.html && httpd -f -p 8080 -h /www'

"${kubectl[@]}" wait --for=condition=Ready "pod/$server_pod" "pod/$agent_pod" --timeout=180s
server_ip="$("${kubectl[@]}" get pod "$server_pod" -o jsonpath='{.status.podIP}')"
agent_ip="$("${kubectl[@]}" get pod "$agent_pod" -o jsonpath='{.status.podIP}')"
if [[ -z "$server_ip" || -z "$agent_ip" ]]; then
  echo "Could not determine both test Pod IPs." >&2
  exit 1
fi

server_response="$("${kubectl[@]}" exec "$server_pod" -- wget -T 8 -qO- "http://$agent_ip:8080/")"
agent_response="$("${kubectl[@]}" exec "$agent_pod" -- wget -T 8 -qO- "http://$server_ip:8080/")"
if [[ "$server_response" != "adriana-agent-pod-ok" || "$agent_response" != "linux-server-pod-ok" ]]; then
  echo "Cross-node Pod HTTP response did not match the expected markers." >&2
  exit 1
fi

echo "Pod-to-Pod HTTP passed in both directions: $server_node <-> $agent_node."
