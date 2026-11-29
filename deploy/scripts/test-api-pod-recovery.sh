#!/usr/bin/env bash
set -euo pipefail

if ! command -v kubectl >/dev/null 2>&1 && [[ -x "$HOME/.local/bin/kubectl" ]]; then
  PATH="$HOME/.local/bin:$PATH"
  export PATH
fi

repository_root="$(git -C "$(dirname "${BASH_SOURCE[0]}")/../.." rev-parse --show-toplevel)"
namespace="${NAMESPACE:-store}"
profile="${MINIKUBE_PROFILE:-distributed-local-one-node}"
current_context="$(kubectl config current-context)"
if [[ "$current_context" != "$profile" ]]; then
  echo "Refusing pod recovery test: expected context $profile, found $current_context." >&2
  exit 1
fi

ready_nodes="$(kubectl get nodes --no-headers | awk '$2 == "Ready" { count++ } END { print count+0 }')"
if [[ "$ready_nodes" != "1" ]]; then
  echo "Refusing pod recovery test: expected one Ready node, found $ready_nodes." >&2
  exit 1
fi

replicas="$(kubectl -n "$namespace" get deployment/api -o jsonpath='{.spec.replicas}')"
ready_replicas="$(kubectl -n "$namespace" get deployment/api -o jsonpath='{.status.readyReplicas}')"
if [[ ! "$replicas" =~ ^[0-9]+$ || ! "$ready_replicas" =~ ^[0-9]+$ ]] ||
  (( replicas < 2 || ready_replicas != replicas )); then
  echo "Refusing pod recovery test: API needs at least two ready replicas." >&2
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
  echo "Could not find a Ready API pod to terminate." >&2
  exit 1
fi

echo "Deleting one stateless API pod ($pod); the Deployment must replace it."
kubectl -n "$namespace" delete pod "$pod" --wait=false
kubectl -n "$namespace" rollout status deployment/api --timeout=5m
echo "API Deployment recovered; running the end-to-end smoke test."
"$repository_root/deploy/scripts/smoke.sh"
