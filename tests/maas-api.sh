#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

helm template enmaas charts/enmaas \
  --show-only templates/maas-api-deployment.yaml >"$test_dir/deployment.yaml"
grep -q 'name: MAAS_DEPLOYMENT_PROFILE' "$test_dir/deployment.yaml"
grep -q 'value: "enmaas"' "$test_dir/deployment.yaml"
grep -q 'name: MAAS_SUBSCRIPTION_MODE' "$test_dir/deployment.yaml"
grep -q 'value: "standalone"' "$test_dir/deployment.yaml"
grep -q 'name: DATABASE_URL' "$test_dir/deployment.yaml"
grep -q 'key: MAAS_DB_URL' "$test_dir/deployment.yaml"
if grep -Eq 'initContainers:|workingDir:|command:' "$test_dir/deployment.yaml"; then
  echo 'FAIL: MaaS API must start directly from its image entrypoint' >&2
  exit 1
fi
grep -q 'readOnlyRootFilesystem: true' "$test_dir/deployment.yaml"

# API, Service, and monitoring must agree when operators change both ports.
helm template enmaas charts/enmaas \
  --set maasApi.ports.http=8181 --set maasApi.ports.metrics=9191 \
  --show-only templates/maas-api-deployment.yaml >"$test_dir/ports.yaml"
grep -q 'containerPort: 8181' "$test_dir/ports.yaml"
grep -q 'containerPort: 9191' "$test_dir/ports.yaml"
grep -q 'value: "0.0.0.0:8181"' "$test_dir/ports.yaml"
grep -q 'value: "9191"' "$test_dir/ports.yaml"
helm template enmaas charts/enmaas \
  --set maasApi.ports.http=8181 --set maasApi.ports.metrics=9191 \
  --show-only templates/maas-api-service.yaml >"$test_dir/service.yaml"
grep -q 'port: 8181' "$test_dir/service.yaml"
grep -q 'port: 9191' "$test_dir/service.yaml"
grep -q 'prometheus.io/port: "9191"' "$test_dir/service.yaml"
helm template enmaas charts/enmaas \
  --set monitoring.serviceMonitor.enabled=true \
  --show-only templates/servicemonitors.yaml >"$test_dir/monitors.yaml"
grep -q 'name: enmaas-maas-api' "$test_dir/monitors.yaml"
helm template enmaas charts/enmaas \
  --set networkPolicy.enabled=true --set maasApi.ports.metrics=9191 \
  --set networkPolicy.monitoringNamespaceLabels.team=monitoring-test \
  --show-only templates/networkpolicies.yaml \
  | awk '/^  name: enmaas-maas-api$/{found=1} found {print} found && /^  egress:/{exit}' \
  >"$test_dir/network.yaml"
grep -q 'team: monitoring-test' "$test_dir/network.yaml"
grep -q 'port: 9191' "$test_dir/network.yaml"

# External database wiring must retain the caller's Secret name and key.
helm template enmaas charts/enmaas -f examples/values-external-postgres.yaml \
  --set externalDatabase.maas.existingSecret=maas-test-db \
  --set externalDatabase.maas.secretKey=CONNECTION_URL \
  --show-only templates/maas-api-deployment.yaml >"$test_dir/external.yaml"
grep -q 'name: maas-test-db' "$test_dir/external.yaml"
grep -q 'key: CONNECTION_URL' "$test_dir/external.yaml"

# Unknown MaaS API settings must fail instead of silently selecting a runtime.
if helm template enmaas charts/enmaas --set maasApi.unknownRuntime=unsupported \
    >"$test_dir/invalid.yaml" 2>"$test_dir/error.log"; then
  echo 'FAIL: unknown MaaS API setting was accepted' >&2
  exit 1
fi
grep -q 'unknownRuntime' "$test_dir/error.log"

echo 'MaaS API contract checks passed.'
