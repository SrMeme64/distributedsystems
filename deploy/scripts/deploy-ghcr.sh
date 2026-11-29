#!/usr/bin/env bash
set -Eeuo pipefail

if [[ "$#" -lt 1 || "$#" -gt 2 ]]; then
  printf 'Uso: %s <sha-<40-hex>|v<semver>> [namespace]\n' "$0" >&2
  exit 2
fi

tag="$1"
namespace="${2:-store}"
if [[ ! "$tag" =~ ^sha-[0-9a-f]{40}$ &&
      ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$ ]]; then
  printf 'Etiqueta inválida; usa el digest de commit sha-<40 hex> o una etiqueta semver v*.\n' >&2
  exit 2
fi

api_image="ghcr.io/srmeme64/distributedsystems/catalog-api:${tag}"
web_image="ghcr.io/srmeme64/distributedsystems/web:${tag}"

kubectl -n "$namespace" set image \
  deployment/api "api=${api_image}" \
  deployment/review-worker "worker=${api_image}" \
  deployment/web "web=${web_image}"

for deployment in api review-worker web; do
  kubectl -n "$namespace" rollout status "deployment/${deployment}" --timeout=5m
done
