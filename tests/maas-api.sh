#!/usr/bin/env bash
set -euo pipefail
umask 077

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

# Older coalesced Helm values can lack the TLS map during --reuse-values.
helm template enmaas charts/enmaas --set maasApi.tls=null \
  --show-only templates/maas-api-deployment.yaml >"$test_dir/old-values.yaml"
grep -A1 'name: SECURE$' "$test_dir/old-values.yaml" | grep -Fq 'value: "false"'

# TLS uses the configured Service DNS and API port throughout the chart.
tls_args=(
  --namespace tls-check
  -f examples/values-multi-provider.yaml
  --set providers.anthropic.enabled=true
  --set maasApi.ports.http=8181
  --set maasApi.tls.enabled=true
  --set maasApi.tls.serverSecret=server-tls
  --set maasApi.tls.caConfigMap=maas-trust
)
helm template enmaas charts/enmaas "${tls_args[@]}" \
  --set securityContextMode=kubernetes \
  --show-only templates/maas-api-deployment.yaml >"$test_dir/tls-server.yaml"
grep -A1 'name: SECURE$' "$test_dir/tls-server.yaml" | grep -Fq 'value: "true"'
grep -Fq 'secretName: "server-tls"' "$test_dir/tls-server.yaml"
grep -Fq 'fsGroup: 1001' "$test_dir/tls-server.yaml"
test "$(grep -c 'scheme: HTTPS' "$test_dir/tls-server.yaml")" -eq 2

helm template enmaas charts/enmaas "${tls_args[@]}" \
  --show-only templates/metering-deployment.yaml \
  --show-only templates/praxis-configmap.yaml \
  --show-only templates/praxis-deployment.yaml \
  --show-only templates/tests/test-connection.yaml >"$test_dir/tls-clients.yaml"
origin='https://enmaas-maas-api.tls-check.svc:8181'
validator="$origin/internal/v1/api-keys/validate"
test "$(grep -Fc "validate_url: \"$validator\"" "$test_dir/tls-clients.yaml")" -eq 3
for name in MAAS_API_URL KEY_SERVICE_URL; do
  grep -A1 "name: $name$" "$test_dir/tls-clients.yaml" | grep -Fq "value: \"$origin\""
done
grep -A1 'name: MAAS_VALIDATE_URL$' "$test_dir/tls-clients.yaml" | grep -Fq "value: \"$validator\""
grep -A1 'name: MAAS_API_CA_FILE$' "$test_dir/tls-clients.yaml" | grep -Fq '/etc/enmaas/maas-ca/ca.crt'
grep -A1 'name: SSL_CERT_FILE$' "$test_dir/tls-clients.yaml" | grep -Fq '/etc/ssl/certs/ca-certificates.crt'
grep -A1 'name: SSL_CERT_DIR$' "$test_dir/tls-clients.yaml" | grep -Fq '/etc/enmaas/maas-ca'
grep -Fq -- "--cacert /etc/enmaas/maas-ca/ca.crt \"$origin/health\"" "$test_dir/tls-clients.yaml"
test "$(grep -Fc 'name: "maas-trust"' "$test_dir/tls-clients.yaml")" -eq 3
if grep -Eq 'secretName: "server-tls"|/etc/enmaas/maas-tls' "$test_dir/tls-clients.yaml"; then
  echo 'FAIL: MaaS server key is referenced by a client' >&2
  exit 1
fi

# Keep the model header through routing, metering, and provider credential
# selection, then remove it before the load balancer on both request chains.
awk '
  /^---$/ { in_chains = 0; chain = ""; removing = 0 }
  /^    filter_chains:$/ { in_chains = 1 }
  in_chains && /^      - name: / { chain = $3; filter = ""; removing = 0 }
  chain && /^          - filter: / { filter = $3; order[chain, filter] = NR; removing = 0 }
  chain && filter == "credential_injection" && /^                strip_client_credential: true$/ { credentials[chain] = NR }
  chain && filter == "headers" && /^            [a-z_]+:/ { removing = ($1 == "request_remove:") }
  chain && filter == "headers" && /^            conditions:/ { conditional[order[chain, filter]] = 1 }
  chain && removing && /^              - x-model$/ {
    scrub[chain] = order[chain, filter]
    count[chain]++
  }
  END {
    split("openai unified", expected)
    for (i in expected) {
      name = expected[i]
      model = order[name, "model_to_header"]
      route = order[name, "intelligent_route"]
      meter = order[name, "external_metering"]
      upstream = order[name, "load_balancer"]
      if (!(count[name] == 1 && !conditional[scrub[name]] && model > 0 && model < route && route < meter &&
            meter < credentials[name] && credentials[name] < scrub[name] && scrub[name] < upstream)) {
        print "FAIL: expected late x-model removal in the " name " filter chain" > "/dev/stderr"
        failed = 1
      }
    }
    exit failed
  }
' "$test_dir/tls-clients.yaml"

# The current PriceTag image uses system roots for cluster-mode login.
helm template enmaas charts/enmaas "${tls_args[@]}" --set metering.managementApi.enabled=false \
  --show-only templates/metering-deployment.yaml >"$test_dir/cluster-login.yaml"
grep -A1 'name: SSL_CERT_DIR$' "$test_dir/cluster-login.yaml" | grep -Fq '/etc/ssl/certs:/etc/pki/tls/certs:/etc/enmaas/maas-ca'

expect_tls_render_failure() {
  local diagnostic="$1"
  shift
  if helm template enmaas charts/enmaas "$@" >"$test_dir/invalid.yaml" 2>"$test_dir/error.log"; then
    echo "FAIL: invalid TLS profile accepted ($diagnostic)" >&2
    exit 1
  fi
  grep -Fq "$diagnostic" "$test_dir/error.log"
}
expect_tls_render_failure 'maasApi.tls.serverSecret is required' "${tls_args[@]}" --set maasApi.tls.serverSecret=
expect_tls_render_failure 'maasApi.tls.caConfigMap is required' "${tls_args[@]}" --set maasApi.tls.caConfigMap=
expect_tls_render_failure 'cannot override MAAS_API_INSECURE_SKIP_VERIFY' "${tls_args[@]}" \
  --set 'metering.extraEnv[0].name=MAAS_API_INSECURE_SKIP_VERIFY' \
  --set-string 'metering.extraEnv[0].value=true'

expect_tls_render_failure 'cannot override DEPLOYMENT_MODE' "${tls_args[@]}" \
  --set 'metering.extraEnv[0].name=DEPLOYMENT_MODE' \
  --set-string 'metering.extraEnv[0].value=cluster'

echo 'MaaS API contract checks passed.'
