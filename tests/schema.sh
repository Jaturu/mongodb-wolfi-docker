#!/usr/bin/env bash
# Renders the chart for every scenario in tests/values/ and validates it with kubeconform.
# Needs helm and kubeconform. KUBE_VERSION picks the schema version, master by default.
set -euo pipefail

cd "$(dirname "$0")/.."
CHART=charts/mongod
KUBE_VERSION=${KUBE_VERSION:-master}

for tool in helm kubeconform; do
  command -v "$tool" >/dev/null || { echo "missing: $tool" >&2; exit 2; }
done

fail=0
for values in tests/values/*.yaml; do
  name=$(basename "$values" .yaml)
  printf '%-12s ' "$name"
  if ! out=$(helm template mongod "$CHART" --namespace db -f "$values" 2>&1); then
    echo "RENDER FAILED"; echo "$out" | sed 's/^/    /'; fail=1; continue
  fi
  if res=$(kubeconform -strict -summary -kubernetes-version "$KUBE_VERSION" - <<<"$out" 2>&1); then
    echo "$res" | tail -1
  else
    echo "INVALID"; echo "$res" | sed 's/^/    /'; fail=1
  fi
done
exit $fail
