#!/usr/bin/env bash
set -euo pipefail

if ! command -v kubectl >/dev/null 2>&1 && [[ -x "$HOME/.local/bin/kubectl" ]]; then
  PATH="$HOME/.local/bin:$PATH"
  export PATH
fi

profile="${MINIKUBE_PROFILE:-distributed-local-one-node}"
namespace="${NAMESPACE:-store}"
current_context="$(kubectl config current-context)"
if [[ "$current_context" != "$profile" ]]; then
  echo "Refusing Redis ACL test: expected context $profile, found $current_context." >&2
  exit 1
fi

kubectl -n "$namespace" exec deployment/redis -- sh -ec '
  key="store:products:cheapest:acl-test-$$"
  cleanup() {
    REDISCLI_AUTH="$REDIS_PASSWORD" \
      redis-cli --user "$REDIS_USERNAME" DEL "$key" >/dev/null 2>&1 || true
  }
  trap cleanup EXIT

  unauthenticated="$(env -u REDISCLI_AUTH redis-cli --no-auth-warning ping 2>&1 || true)"
  case "$unauthenticated" in
    NOAUTH*) ;;
    *) echo "Redis accepted unauthenticated access." >&2; exit 1 ;;
  esac

  stored="$(REDISCLI_AUTH="$REDIS_PASSWORD" \
    redis-cli --user "$REDIS_USERNAME" SET "$key" allowed 2>&1 || true)"
  [ "$stored" = "OK" ] || {
    echo "Redis ACL rejected a write under the permitted key prefix." >&2
    exit 1
  }
  value="$(REDISCLI_AUTH="$REDIS_PASSWORD" \
    redis-cli --user "$REDIS_USERNAME" GET "$key" 2>&1 || true)"
  [ "$value" = "allowed" ] || {
    echo "Redis ACL rejected a read under the permitted key prefix." >&2
    exit 1
  }

  denied="$(REDISCLI_AUTH="$REDIS_PASSWORD" \
    redis-cli --user "$REDIS_USERNAME" SET unrelated:key denied 2>&1 || true)"
  case "$denied" in
    *NOPERM*) ;;
    *) echo "Redis ACL allowed a key outside the API prefix." >&2; exit 1 ;;
  esac

  echo "Redis ACL verified: unauthenticated access and out-of-prefix keys are denied."
'
