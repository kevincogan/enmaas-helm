# EnMaaS Helm Chart

Helm chart for deploying **Enterprise Models-as-a-Service (EnMaaS)** on OpenShift and Kubernetes.

It deploys the complete EnMaaS stack using pinned `quay.io/redhat-et/*` images by default:

| Component | Default Image | Role |
|---|---|---|
| **Praxis AI Gateway** | `quay.io/redhat-et/praxis-ai` | OpenAI & Anthropic API proxy, API-key authentication, intelligent routing, SSE token metering |
| **MaaS API** | `quay.io/redhat-et/enmaas-api` | API key issuance, revocation, and internal key validation (`/internal/v1/api-keys/validate`) |
| **PriceTag Metering & Dashboard** | `quay.io/redhat-et/secure-single-server-pricetag-metering` | Real-time quota enforcement, spend tracking, management & partner APIs, web dashboard |
| **PostgreSQL** *(optional)* | `registry.access.redhat.com/hi/postgresql` | Bundled PostgreSQL 17 FIPS (`restricted-v2` safe) with separate `maas` and `metering` databases; disable to bring your own RDS/CNPG database |

## Security Defaults

- **Bring your own provider Secrets**: Upstream LLM API keys (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, Vertex SA JSON, custom upstreams) are **never** stored in `values.yaml`. Every enabled provider references a pre-existing Kubernetes `Secret` via `existingSecret`.
- **Pod Security `restricted` / OpenShift `restricted-v2` compatible**: All workloads run non-root with `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]`, `seccompProfile.type: RuntimeDefault`, no hardcoded UIDs, and `readOnlyRootFilesystem: true` on all application containers.
- **Stable auto-generated internal Secrets**: Internal M2M auth, session, management API, and bundled Postgres credentials are auto-generated on first install and preserved across `helm upgrade` via `lookup`, or can be supplied externally via `existingSecret`.

---

## Quick Start (OpenShift / ROSA)

### 1. Create the namespace and your model provider Secret

Pick the provider(s) you want to enable and create the corresponding Kubernetes Secret.

**OpenAI:**
```bash
kubectl create namespace enmaas
kubectl -n enmaas create secret generic enmaas-provider-credentials \
  --from-literal=OPENAI_API_KEY="$OPENAI_API_KEY"
```

**Anthropic:**
```bash
kubectl -n enmaas create secret generic enmaas-provider-credentials \
  --from-literal=ANTHROPIC_API_KEY="$ANTHROPIC_API_KEY"
```

**Google Vertex AI:**
```bash
kubectl -n enmaas create secret generic enmaas-vertex-sa-key \
  --from-file=sa-key.json=/path/to/gcp-sa-key.json
```

### 2. Install the chart

Discover your OpenShift cluster apps domain (optional, enables path-split Routes for OpenAI + Anthropic + Dashboard):

```bash
APPS_DOMAIN=$(oc get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}')

helm upgrade --install enmaas ./charts/enmaas \
  -n enmaas \
  --set routes.domain="$APPS_DOMAIN" \
  --wait --timeout 5m
```

If you omit `routes.domain`, OpenShift auto-generates hostnames for single gateway and dashboard Routes.

### 3. Verify with Helm test

```bash
helm test enmaas -n enmaas
```

### 4. Provision a user, monthly budget, and API key

Retrieve the auto-generated Management API token and create a user with a `$5.00` monthly budget:

```bash
DASHBOARD_HOST=$(oc -n enmaas get route enmaas-dash-health -o jsonpath='{.spec.host}')
GATEWAY_HOST=$(oc -n enmaas get route enmaas-gw-health -o jsonpath='{.spec.host}')
MGMT_TOKEN=$(kubectl -n enmaas get secret enmaas-management-api -o jsonpath='{.data.token}' | base64 -d)

# 1. Create user
curl -fsS -X PUT "https://${DASHBOARD_HOST}/api/v1/management/users" \
  -H "Authorization: Bearer ${MGMT_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"subject":"alice","name":"Alice"}'

# 2. Set $5 monthly budget
curl -fsS -X PUT "https://${DASHBOARD_HOST}/api/v1/management/budgets" \
  -H "Authorization: Bearer ${MGMT_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"subject":"alice","monthly_usd":5.0}'

# 3. Issue API key
API_KEY=$(curl -fsS -X POST "https://${DASHBOARD_HOST}/api/v1/management/keys" \
  -H "Authorization: Bearer ${MGMT_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"subject":"alice","name":"default","expiresIn":"30d"}' | jq -r '.key')

# 4. Call the gateway
curl -fsS "https://${GATEWAY_HOST}/v1/chat/completions" \
  -H "Authorization: Bearer ${API_KEY}" \
  -H "Content-Type: application/json" \
  -d '{"model":"gpt-5.4-mini","messages":[{"role":"user","content":"Hello!"}],"max_completion_tokens":32}'
```

---

## Standard Kubernetes (Ingress + External PostgreSQL)

Set `securityContextMode: "kubernetes"` (assigns numeric UID/GIDs matching each image for kubelet `runAsNonRoot` enforcement), disable OpenShift Routes, and enable Kubernetes Ingress:

```bash
helm upgrade --install enmaas ./charts/enmaas \
  -n enmaas --create-namespace \
  -f examples/values-external-postgres.yaml
```

---

## Examples

Ready-to-use value overrides are provided in `examples/`:

- `examples/values-openai.yaml` — OpenAI with bundled PostgreSQL on OpenShift
- `examples/values-anthropic.yaml` — Direct Anthropic Messages API (`/v1/messages`)
- `examples/values-multi-provider.yaml` — OpenAI + Vertex AI (Gemini & Claude) + custom vLLM upstream
- `examples/values-external-postgres.yaml` — External PostgreSQL + Kubernetes Ingress + NetworkPolicies

---

## Key Configuration Values

| Parameter | Default | Description |
|---|---|---|
| `securityContextMode` | `"openshift"` | `"openshift"` (SCC-assigned UIDs) or `"kubernetes"` (explicit numeric UIDs/fsGroup) |
| `providers.openai.enabled` | `true` | Enable OpenAI upstream routing |
| `providers.openai.existingSecret` | `"enmaas-provider-credentials"` | Pre-existing Secret containing OpenAI API key |
| `providers.openai.secretKey` | `"OPENAI_API_KEY"` | Key inside `existingSecret` |
| `providers.anthropic.enabled` | `false` | Enable direct Anthropic Messages upstream |
| `providers.vertex.enabled` | `false` | Enable Google Cloud Vertex AI (Gemini and/or Claude) |
| `providers.custom` | `[]` | Additional custom OpenAI/Anthropic-compatible upstreams (vLLM, LiteLLM, etc.) |
| `praxis.replicaCount` | `2` | Praxis gateway replicas |
| `praxis.apiKeyAuth.cacheTtlSeconds` | `0` | API key validation cache TTL (`0` = immediate revocation) |
| `praxis.metering.failOpen` | `true` | Fail open if metering is unreachable (set `false` to fail closed during outages) |
| `maasApi.flavor` | `"python"` | `"python"` (`quay.io/redhat-et/enmaas-api`) or `"go"` (`redhat-et/maas-api`) |
| `metering.managementApi.enabled` | `true` | Enable `/api/v1/management/*` control-plane API |
| `postgresql.enabled` | `true` | Deploy bundled PostgreSQL 17 StatefulSet |
| `externalDatabase.maas.existingSecret` | `""` | Secret with `MAAS_DB_URL` when `postgresql.enabled=false` |
| `externalDatabase.metering.existingSecret` | `""` | Secret with `METERING_DB_URL` when `postgresql.enabled=false` |
| `routes.enabled` | `true` | Create OpenShift `Route` resources |
| `routes.domain` | `""` | Cluster ingress domain for path-split Routes (empty = auto-generated hosts) |
| `ingress.enabled` | `false` | Create Kubernetes `Ingress` resources |
| `networkPolicy.enabled` | `false` | Create default-deny + scoped allow `NetworkPolicy` resources |
| `monitoring.serviceMonitor.enabled` | `false` | Create Prometheus Operator `ServiceMonitor` resources |

## Development & Validation

```bash
make lint          # Run helm lint across default and example values
make template-all  # Render all scenarios (OpenShift, K8s Ingress, multi-provider, external DB)
```
