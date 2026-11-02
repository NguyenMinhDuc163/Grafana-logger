#!/usr/bin/env bash
set -euo pipefail

project_dir=$(cd "$(dirname "$0")" && pwd)
victorialogs_url=${VICTORIALOGS_URL:-http://127.0.0.1:9428}
if [[ ! "$victorialogs_url" =~ ^https?://[^/]+$ ]]; then
  printf '%s\n' 'VICTORIALOGS_URL must be an HTTP(S) origin without a path.' >&2
  exit 2
fi
kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f -
kubectl -n observability create configmap vector-k3s-config \
  --from-file="vector.yaml=$project_dir/vector.yaml" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl -n observability create configmap vector-k3s-endpoint \
  --from-literal="url=$victorialogs_url" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f "$project_dir/rbac.yaml"
kubectl apply -f "$project_dir/daemonset.yaml"
kubectl -n observability rollout restart daemonset/vector-k3s
kubectl -n observability rollout status daemonset/vector-k3s --timeout=3m
