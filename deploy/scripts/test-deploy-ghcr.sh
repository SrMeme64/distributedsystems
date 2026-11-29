#!/usr/bin/env bash
set -Eeuo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
test_dir="$(mktemp -d)"
cleanup() {
  rm -f -- "$test_dir/kubectl" "$test_dir/calls"
  rmdir -- "$test_dir"
}
trap cleanup EXIT

cat > "$test_dir/kubectl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$KUBECTL_LOG"
EOF
chmod +x "$test_dir/kubectl"
export PATH="$test_dir:$PATH"
export KUBECTL_LOG="$test_dir/calls"

sha_tag="sha-0123456789abcdef0123456789abcdef01234567"
"$script_dir/deploy-ghcr.sh" "$sha_tag"
grep -Fqx -- "-n store set image deployment/api api=ghcr.io/srmeme64/distributedsystems/catalog-api:${sha_tag} deployment/review-worker worker=ghcr.io/srmeme64/distributedsystems/catalog-api:${sha_tag} deployment/web web=ghcr.io/srmeme64/distributedsystems/web:${sha_tag}" "$KUBECTL_LOG"

semver_tag="v1.2.3-rc.1"
"$script_dir/deploy-ghcr.sh" "$semver_tag" test
grep -Fqx -- "-n test set image deployment/api api=ghcr.io/srmeme64/distributedsystems/catalog-api:${semver_tag} deployment/review-worker worker=ghcr.io/srmeme64/distributedsystems/catalog-api:${semver_tag} deployment/web web=ghcr.io/srmeme64/distributedsystems/web:${semver_tag}" "$KUBECTL_LOG"

if "$script_dir/deploy-ghcr.sh" invalid >/dev/null 2>&1; then
  printf 'Invalid image tag was accepted.\n' >&2
  exit 1
fi

test "$(grep -c 'rollout status' "$KUBECTL_LOG")" -eq 6
