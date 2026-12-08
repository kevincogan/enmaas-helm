{{/*
Expand the name of the chart.
*/}}
{{- define "enmaas.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "enmaas.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Component resource name: {{ include "enmaas.componentName" (dict "root" . "component" "praxis") }}
*/}}
{{- define "enmaas.componentName" -}}
{{- printf "%s-%s" (include "enmaas.fullname" .root) .component | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "enmaas.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels.
*/}}
{{- define "enmaas.labels" -}}
helm.sh/chart: {{ include "enmaas.chart" .root }}
{{ include "enmaas.selectorLabels" . }}
{{- if .root.Chart.AppVersion }}
app.kubernetes.io/version: {{ .root.Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
{{- end }}

{{/*
Selector labels for a component.
*/}}
{{- define "enmaas.selectorLabels" -}}
app.kubernetes.io/name: {{ include "enmaas.name" .root }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{/*
Render an image reference supporting tag, digest, or both.
Usage: {{ include "enmaas.image" .Values.praxis.image }}
*/}}
{{- define "enmaas.image" -}}
{{- if and .tag .digest -}}
{{- printf "%s:%s@%s" .repository .tag .digest -}}
{{- else if .digest -}}
{{- printf "%s@%s" .repository .digest -}}
{{- else if .tag -}}
{{- printf "%s:%s" .repository .tag -}}
{{- else -}}
{{- fail (printf "image %s must specify either tag or digest" .repository) -}}
{{- end -}}
{{- end }}

{{/*
Secret name helpers.
*/}}
{{- define "enmaas.maasTLSEnabled" -}}
{{- dig "enabled" false (default dict .Values.maasApi.tls) -}}
{{- end -}}

{{- define "enmaas.maasURL" -}}
{{- $name := include "enmaas.componentName" (dict "root" . "component" "maas-api") -}}
{{- if eq (include "enmaas.maasTLSEnabled" .) "true" -}}
{{- printf "https://%s.%s.svc:%d" $name .Release.Namespace (int .Values.maasApi.ports.http) -}}
{{- else -}}
{{- printf "http://%s:%d" $name (int .Values.maasApi.ports.http) -}}
{{- end -}}
{{- end -}}

{{- define "enmaas.maasCAMount" -}}
- name: maas-ca
  mountPath: /etc/enmaas/maas-ca
  readOnly: true
{{- end -}}

{{- define "enmaas.maasCAVolume" -}}
- name: maas-ca
  configMap:
    name: {{ required "maasApi.tls.caConfigMap is required when MaaS TLS is enabled" .Values.maasApi.tls.caConfigMap | quote }}
    items:
      - key: ca.crt
        path: ca.crt
{{- end -}}

{{/*
Reject only overrides of the selected TLS profile's transport settings.
*/}}
{{- define "enmaas.assertMaaSTLSSettings" -}}
{{- range .env -}}
  {{- if has .name $.reserved -}}
    {{- fail (printf "%s.extraEnv cannot override %s when MaaS TLS is enabled" $.component .name) -}}
  {{- end -}}
{{- end -}}
{{- end -}}

{{- define "enmaas.internalAuthSecretName" -}}
{{- default (include "enmaas.componentName" (dict "root" . "component" "internal-auth")) .Values.secrets.internalAuth.existingSecret }}
{{- end }}

{{- define "enmaas.userManagementSecretName" -}}
{{- default (include "enmaas.componentName" (dict "root" . "component" "user-management-api")) .Values.secrets.userManagement.existingSecret }}
{{- end }}

{{- define "enmaas.managementApiSecretName" -}}
{{- default (include "enmaas.componentName" (dict "root" . "component" "management-api")) .Values.secrets.managementApi.existingSecret }}
{{- end }}

{{- define "enmaas.sessionSecretName" -}}
{{- default (include "enmaas.componentName" (dict "root" . "component" "session")) .Values.secrets.session.existingSecret }}
{{- end }}

{{- define "enmaas.dbSecretName" -}}
{{- default (include "enmaas.componentName" (dict "root" . "component" "db-credentials")) .Values.postgresql.auth.existingSecret }}
{{- end }}

{{- define "enmaas.maasDbSecretName" -}}
{{- if .Values.postgresql.enabled }}
{{- include "enmaas.dbSecretName" . }}
{{- else }}
{{- required "externalDatabase.maas.existingSecret is required when postgresql.enabled=false" .Values.externalDatabase.maas.existingSecret }}
{{- end }}
{{- end }}

{{- define "enmaas.maasDbSecretKey" -}}
{{- if .Values.postgresql.enabled }}
{{- "MAAS_DB_URL" }}
{{- else }}
{{- default "MAAS_DB_URL" .Values.externalDatabase.maas.secretKey }}
{{- end }}
{{- end }}

{{- define "enmaas.meteringDbSecretName" -}}
{{- if .Values.postgresql.enabled }}
{{- include "enmaas.dbSecretName" . }}
{{- else }}
{{- required "externalDatabase.metering.existingSecret is required when postgresql.enabled=false" .Values.externalDatabase.metering.existingSecret }}
{{- end }}
{{- end }}

{{- define "enmaas.meteringDbSecretKey" -}}
{{- if .Values.postgresql.enabled }}
{{- "METERING_DB_URL" }}
{{- else }}
{{- default "METERING_DB_URL" .Values.externalDatabase.metering.secretKey }}
{{- end }}
{{- end }}

{{/*
Provider detection helpers.
*/}}
{{- define "enmaas.hasOpenaiProviders" -}}
{{- $has := false -}}
{{- if .Values.providers.openai.enabled }}{{- $has = true }}{{- end -}}
{{- if .Values.providers.vertex.enabled -}}
  {{- if gt (len (default (list) .Values.providers.vertex.openaiModels)) 0 }}{{- $has = true }}{{- end -}}
{{- end -}}
{{- range (default (list) .Values.providers.custom) -}}
  {{- if eq (default "openai" .dialect) "openai" }}{{- $has = true }}{{- end -}}
{{- end -}}
{{- if $has }}true{{- end -}}
{{- end }}

{{- define "enmaas.hasUnifiedProviders" -}}
{{- $has := false -}}
{{- if .Values.providers.anthropic.enabled }}{{- $has = true }}{{- end -}}
{{- if .Values.providers.vertex.enabled -}}
  {{- if gt (len (default (list) .Values.providers.vertex.anthropicModels)) 0 }}{{- $has = true }}{{- end -}}
{{- end -}}
{{- range (default (list) .Values.providers.custom) -}}
  {{- if eq (default "openai" .dialect) "anthropic" }}{{- $has = true }}{{- end -}}
{{- end -}}
{{- if $has }}true{{- end -}}
{{- end }}

{{- define "enmaas.hasVertexModels" -}}
{{- if .Values.providers.vertex.enabled -}}
  {{- $o := len (default (list) .Values.providers.vertex.openaiModels) -}}
  {{- $a := len (default (list) .Values.providers.vertex.anthropicModels) -}}
  {{- if or (gt $o 0) (gt $a 0) }}true{{- end -}}
{{- end -}}
{{- end }}

{{/*
Compute HTTP Host header value matching endpoint host/port and TLS setting.
*/}}
{{- define "enmaas.hostHeader" -}}
{{- $tls := dig "tls" "enabled" true . -}}
{{- $port := int (default (ternary 443 80 $tls) .port) -}}
{{- if or (and $tls (eq $port 443)) (and (not $tls) (eq $port 80)) -}}
  {{- .host -}}
{{- else -}}
  {{- printf "%s:%d" .host $port -}}
{{- end -}}
{{- end }}

{{/*
Shared list of dashboard/metering public paths (used by both OpenShift Routes and K8s Ingress).
*/}}
{{- define "enmaas.dashboardRoutesJson" -}}
{{- list
  (dict "suffix" "dash-login"      "path" "/login")
  (dict "suffix" "dash-logout"     "path" "/logout")
  (dict "suffix" "dash-dashboard"  "path" "/dashboard")
  (dict "suffix" "dash-admin"      "path" "/admin")
  (dict "suffix" "dash-manager"    "path" "/manager")
  (dict "suffix" "dash-me"         "path" "/me")
  (dict "suffix" "dash-welcome"    "path" "/welcome")
  (dict "suffix" "dash-whoami"     "path" "/whoami")
  (dict "suffix" "dash-health"     "path" "/health")
  (dict "suffix" "dash-ready"      "path" "/ready")
  (dict "suffix" "dash-api-whoami" "path" "/api/v1/whoami")
  (dict "suffix" "dash-api-dash"   "path" "/api/v1/dashboard")
  (dict "suffix" "dash-api-admin"  "path" "/api/v1/admin")
  (dict "suffix" "dash-api-mgmt"   "path" "/api/v1/management")
  (dict "suffix" "dash-api-price"  "path" "/api/v1/pricing")
  (dict "suffix" "dash-api-me"     "path" "/api/v1/me")
  (dict "suffix" "dash-api-models" "path" "/api/v1/models")
  (dict "suffix" "dash-api-users"  "path" "/api/v1/users")
  | toJson -}}
{{- end }}

{{/*
When running live against an existing cluster namespace (lookup returns the default ServiceAccount)
and validateExistingSecrets is enabled, verify that a user-supplied existingSecret exists and
contains the expected key(s) so installs fail fast with actionable instructions instead of Pending pods.
*/}}
{{- define "enmaas.assertExistingSecret" -}}
{{- $root := .root -}}
{{- $field := .field -}}
{{- $name := .name -}}
{{- $keys := .keys -}}
{{- if not $name -}}
  {{- fail (printf "%s.existingSecret must be non-empty." $field) -}}
{{- end -}}
{{- range $k := $keys -}}
  {{- if not $k -}}
    {{- fail (printf "%s.secretKey must be non-empty." $field) -}}
  {{- end -}}
{{- end -}}
{{- if $root.Values.validateExistingSecrets -}}
  {{- $liveNs := lookup "v1" "ServiceAccount" $root.Release.Namespace "default" -}}
  {{- if not (empty $liveNs) -}}
    {{- $sec := lookup "v1" "Secret" $root.Release.Namespace $name -}}
    {{- if empty $sec -}}
      {{- fail (printf "%s references Secret %q in namespace %q, which does not exist. Create it before installing (e.g. kubectl -n %s create secret generic %s --from-literal=%s=...), or set validateExistingSecrets=false if managed asynchronously." $field $name $root.Release.Namespace $root.Release.Namespace $name (index $keys 0)) -}}
    {{- end -}}
    {{- $data := default dict $sec.data -}}
    {{- range $k := $keys -}}
      {{- if not (hasKey $data $k) -}}
        {{- fail (printf "%s references key %q in Secret %q (namespace %q), but that key is missing from the Secret." $field $k $name $root.Release.Namespace) -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/*
Validate provider, secret, network policy, and database configuration early with clear messages.
*/}}
{{- define "enmaas.validate" -}}
{{- $hasOpenai := include "enmaas.hasOpenaiProviders" . -}}
{{- $hasUnified := include "enmaas.hasUnifiedProviders" . -}}
{{- if and (not $hasOpenai) (not $hasUnified) -}}
  {{- fail "At least one model provider must be enabled under providers (e.g. providers.openai.enabled=true)." -}}
{{- end -}}
{{- if .Values.providers.openai.enabled -}}
  {{- include "enmaas.assertExistingSecret" (dict "root" . "field" "providers.openai" "name" .Values.providers.openai.existingSecret "keys" (list .Values.providers.openai.secretKey)) -}}
  {{- if eq (len (default (list) .Values.providers.openai.models)) 0 -}}
    {{- fail "providers.openai.models must contain at least one model when providers.openai.enabled=true." -}}
  {{- end -}}
{{- end -}}
{{- if .Values.providers.anthropic.enabled -}}
  {{- include "enmaas.assertExistingSecret" (dict "root" . "field" "providers.anthropic" "name" .Values.providers.anthropic.existingSecret "keys" (list .Values.providers.anthropic.secretKey)) -}}
  {{- if eq (len (default (list) .Values.providers.anthropic.models)) 0 -}}
    {{- fail "providers.anthropic.models must contain at least one model when providers.anthropic.enabled=true." -}}
  {{- end -}}
{{- end -}}
{{- if .Values.providers.vertex.enabled -}}
  {{- if not .Values.providers.vertex.project -}}
    {{- fail "providers.vertex.project is required when providers.vertex.enabled=true." -}}
  {{- end -}}
  {{- include "enmaas.assertExistingSecret" (dict "root" . "field" "providers.vertex" "name" .Values.providers.vertex.existingSecret "keys" (list .Values.providers.vertex.secretKey)) -}}
  {{- if not (include "enmaas.hasVertexModels" .) -}}
    {{- fail "providers.vertex.enabled=true requires at least one model under providers.vertex.openaiModels or providers.vertex.anthropicModels." -}}
  {{- end -}}
{{- end -}}
{{- $seenCustom := dict -}}
{{- $reservedNames := list "openai" "anthropic" "vertex" -}}
{{- range .Values.providers.custom -}}
  {{- if not .name -}}
    {{- fail "Every entry under providers.custom must define a non-empty name." -}}
  {{- end -}}
  {{- if has .name $reservedNames -}}
    {{- fail (printf "providers.custom name %q collides with a built-in provider name (%s)." .name (join ", " $reservedNames)) -}}
  {{- end -}}
  {{- if hasKey $seenCustom .name -}}
    {{- fail (printf "Duplicate custom provider name %q under providers.custom." .name) -}}
  {{- end -}}
  {{- $_ := set $seenCustom .name true -}}
  {{- if not .host -}}
    {{- fail (printf "providers.custom[%s].host is required." .name) -}}
  {{- end -}}
  {{- $dialect := default "openai" .dialect -}}
  {{- if not (has $dialect (list "openai" "anthropic")) -}}
    {{- fail (printf "providers.custom[%s].dialect must be 'openai' or 'anthropic', got %q." .name $dialect) -}}
  {{- end -}}
  {{- if eq (len (default (list) .models)) 0 -}}
    {{- fail (printf "providers.custom[%s].models must contain at least one model." .name) -}}
  {{- end -}}
  {{- $authType := default "bearer" (dig "auth" "type" "bearer" .) -}}
  {{- if ne $authType "none" -}}
    {{- include "enmaas.assertExistingSecret" (dict "root" $ "field" (printf "providers.custom[%s].auth" .name) "name" (dig "auth" "existingSecret" "" .) "keys" (list (dig "auth" "secretKey" "" .))) -}}
  {{- end -}}
{{- end -}}
{{- range $secField, $secCfg := dict "secrets.internalAuth" .Values.secrets.internalAuth "secrets.userManagement" .Values.secrets.userManagement "secrets.session" .Values.secrets.session -}}
  {{- if not $secCfg.secretKey -}}
    {{- fail (printf "%s.secretKey must be non-empty." $secField) -}}
  {{- end -}}
  {{- if $secCfg.existingSecret -}}
    {{- include "enmaas.assertExistingSecret" (dict "root" $ "field" $secField "name" $secCfg.existingSecret "keys" (list $secCfg.secretKey)) -}}
  {{- end -}}
{{- end -}}
{{- if .Values.metering.managementApi.enabled -}}
  {{- if not .Values.secrets.managementApi.secretKey -}}
    {{- fail "secrets.managementApi.secretKey must be non-empty when metering.managementApi.enabled=true." -}}
  {{- end -}}
  {{- if .Values.secrets.managementApi.existingSecret -}}
    {{- include "enmaas.assertExistingSecret" (dict "root" . "field" "secrets.managementApi" "name" .Values.secrets.managementApi.existingSecret "keys" (list .Values.secrets.managementApi.secretKey)) -}}
  {{- end -}}
{{- end -}}
{{- if and .Values.praxis.enmaasPolicy.enabled .Values.praxis.enmaasPolicy.qosKeys.existingSecret -}}
  {{- include "enmaas.assertExistingSecret" (dict "root" . "field" "praxis.enmaasPolicy.qosKeys" "name" .Values.praxis.enmaasPolicy.qosKeys.existingSecret "keys" (list .Values.metering.qos.keyAliasPremium .Values.metering.qos.keyAliasMain .Values.metering.qos.keyAliasRateLimit)) -}}
{{- end -}}
{{- if .Values.metering.partnerApi.existingSecret -}}
  {{- include "enmaas.assertExistingSecret" (dict "root" . "field" "metering.partnerApi" "name" .Values.metering.partnerApi.existingSecret "keys" (list "usage-report" "model-policy" "model-catalog" "usage-report-air" "usage-report-aibt" "model-policy-aibt" "model-catalog-aibt")) -}}
{{- end -}}
{{- if .Values.praxis.enmaasPolicy.enabled -}}
  {{- $allowedQosEnforcement := list "off" "soft" "hard" -}}
  {{- if not (has .Values.praxis.enmaasPolicy.qosEnforcement $allowedQosEnforcement) -}}
    {{- fail (printf "praxis.enmaasPolicy.qosEnforcement (%q) must be one of: %s." .Values.praxis.enmaasPolicy.qosEnforcement (join ", " $allowedQosEnforcement)) -}}
  {{- end -}}
  {{- $allowedCredentialModes := list "shadow" "enforce" -}}
  {{- if not (has .Values.praxis.enmaasPolicy.credentialMode $allowedCredentialModes) -}}
    {{- fail (printf "praxis.enmaasPolicy.credentialMode (%q) must be one of: %s." .Values.praxis.enmaasPolicy.credentialMode (join ", " $allowedCredentialModes)) -}}
  {{- end -}}
{{- end -}}
{{- $allowedMeteringModes := list "all" "api" "rollup" -}}
{{- if not (has .Values.metering.mode $allowedMeteringModes) -}}
  {{- fail (printf "metering.mode (%q) must be one of: %s." .Values.metering.mode (join ", " $allowedMeteringModes)) -}}
{{- end -}}
{{- if .Values.postgresql.enabled -}}
  {{- $pgIdentRe := "^[a-zA-Z_][a-zA-Z0-9_]*$" -}}
  {{- range $field, $val := dict "maasUsername" .Values.postgresql.maasUsername "maasDatabase" .Values.postgresql.maasDatabase "meteringUsername" .Values.postgresql.meteringUsername "meteringDatabase" .Values.postgresql.meteringDatabase -}}
    {{- if not (regexMatch $pgIdentRe (toString $val)) -}}
      {{- fail (printf "postgresql.%s (%q) must be a valid PostgreSQL identifier matching %s." $field $val $pgIdentRe) -}}
    {{- end -}}
  {{- end -}}
  {{- $allowedSslModes := list "disable" "allow" "prefer" "require" "verify-ca" "verify-full" -}}
  {{- $sslMode := default "prefer" .Values.postgresql.sslMode -}}
  {{- if not (has $sslMode $allowedSslModes) -}}
    {{- fail (printf "postgresql.sslMode (%q) must be one of: %s." $sslMode (join ", " $allowedSslModes)) -}}
  {{- end -}}
  {{- if .Values.postgresql.auth.existingSecret -}}
    {{- include "enmaas.assertExistingSecret" (dict "root" . "field" "postgresql.auth" "name" .Values.postgresql.auth.existingSecret "keys" (list "POSTGRES_PASSWORD" "MAAS_PASSWORD" "METERING_PASSWORD" "MAAS_DB_URL" "METERING_DB_URL")) -}}
  {{- end -}}
{{- else -}}
  {{- include "enmaas.assertExistingSecret" (dict "root" . "field" "externalDatabase.maas" "name" .Values.externalDatabase.maas.existingSecret "keys" (list (default "MAAS_DB_URL" .Values.externalDatabase.maas.secretKey))) -}}
  {{- include "enmaas.assertExistingSecret" (dict "root" . "field" "externalDatabase.metering" "name" .Values.externalDatabase.metering.existingSecret "keys" (list (default "METERING_DB_URL" .Values.externalDatabase.metering.secretKey))) -}}
  {{- if .Values.externalDatabase.meteringRead.existingSecret -}}
    {{- include "enmaas.assertExistingSecret" (dict "root" . "field" "externalDatabase.meteringRead" "name" .Values.externalDatabase.meteringRead.existingSecret "keys" (list (default "READ_DATABASE_URL" .Values.externalDatabase.meteringRead.secretKey))) -}}
  {{- end -}}
  {{- if and .Values.networkPolicy.enabled (eq (len (default (list) .Values.networkPolicy.externalDatabaseCidrs)) 0) -}}
    {{- fail "networkPolicy.externalDatabaseCidrs must list at least one CIDR when networkPolicy.enabled=true and postgresql.enabled=false." -}}
  {{- end -}}
{{- end -}}
{{- if and .Values.networkPolicy.enabled .Values.metering.automountServiceAccountToken (eq (len (default (list) .Values.networkPolicy.kubernetesApiPorts)) 0) -}}
  {{- fail "networkPolicy.kubernetesApiPorts must list at least one port when networkPolicy.enabled=true and metering.automountServiceAccountToken=true." -}}
{{- end -}}
{{- $secMode := default "openshift" .Values.securityContextMode -}}
{{- if not (has $secMode (list "openshift" "kubernetes")) -}}
  {{- fail (printf "securityContextMode (%q) must be 'openshift' or 'kubernetes'." $secMode) -}}
{{- end -}}
{{- end }}

{{/*
Compute resolved hostnames for OpenShift Routes / Ingress and welcome URLs.
*/}}
{{- define "enmaas.routeGatewayHost" -}}
{{- if .Values.routes.gateway.host -}}
  {{- .Values.routes.gateway.host -}}
{{- else if .Values.routes.domain -}}
  {{- printf "%s-gateway-%s.%s" (include "enmaas.fullname" .) .Release.Namespace .Values.routes.domain -}}
{{- end -}}
{{- end }}

{{- define "enmaas.routeDashboardHost" -}}
{{- if .Values.routes.dashboard.host -}}
  {{- .Values.routes.dashboard.host -}}
{{- else if .Values.routes.domain -}}
  {{- printf "%s-dashboard-%s.%s" (include "enmaas.fullname" .) .Release.Namespace .Values.routes.domain -}}
{{- end -}}
{{- end }}

{{- define "enmaas.welcomeGatewayUrl" -}}
{{- if .Values.metering.welcomeGatewayUrl -}}
  {{- .Values.metering.welcomeGatewayUrl -}}
{{- else if and .Values.routes.enabled (include "enmaas.routeGatewayHost" .) -}}
  {{- printf "https://%s" (include "enmaas.routeGatewayHost" .) -}}
{{- else if and .Values.ingress.enabled .Values.ingress.gateway.host -}}
  {{- printf "https://%s" .Values.ingress.gateway.host -}}
{{- else -}}
  {{- printf "http://%s:%d" (include "enmaas.componentName" (dict "root" . "component" "praxis")) (int .Values.praxis.ports.openai) -}}
{{- end -}}
{{- end }}

{{- define "enmaas.welcomeDashboardUrl" -}}
{{- if .Values.metering.welcomeDashboardUrl -}}
  {{- .Values.metering.welcomeDashboardUrl -}}
{{- else if and .Values.routes.enabled (include "enmaas.routeDashboardHost" .) -}}
  {{- printf "https://%s" (include "enmaas.routeDashboardHost" .) -}}
{{- else if and .Values.ingress.enabled .Values.ingress.dashboard.host -}}
  {{- printf "https://%s" .Values.ingress.dashboard.host -}}
{{- else -}}
  {{- printf "http://%s:%d" (include "enmaas.componentName" (dict "root" . "component" "metering")) (int .Values.metering.ports.http) -}}
{{- end -}}
{{- end }}

{{/*
Env var name for a custom provider secret.
*/}}
{{- define "enmaas.customProviderEnvVar" -}}
{{- printf "CUSTOM_PROVIDER_%s_API_KEY" (.name | upper | replace "-" "_" | replace "." "_") -}}
{{- end }}

{{/*
Shared pod scheduling helpers (component overrides fall back to global).
*/}}
{{- define "enmaas.nodeSelector" -}}
{{- $ns := default .root.Values.nodeSelector .componentNodeSelector -}}
{{- if $ns }}
nodeSelector:
{{- toYaml $ns | nindent 2 }}
{{- end }}
{{- end }}

{{- define "enmaas.tolerations" -}}
{{- $tol := default .root.Values.tolerations .componentTolerations -}}
{{- if $tol }}
tolerations:
{{- toYaml $tol | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Render a PSS-restricted podSecurityContext compatible with both OpenShift restricted-v2
("openshift" mode omits runAsUser/fsGroup so SCC assigns the namespace range) and
vanilla Kubernetes ("kubernetes" mode sets verified numeric UIDs/GIDs matching each image).
Usage: {{ include "enmaas.podSecurityContext" (dict "root" . "component" "postgresql" "override" .Values.postgresql.podSecurityContext) }}
*/}}
{{- define "enmaas.podSecurityContext" -}}
{{- $base := dict "runAsNonRoot" true "seccompProfile" (dict "type" "RuntimeDefault") -}}
{{- if eq (default "openshift" .root.Values.securityContextMode) "kubernetes" -}}
  {{- if eq .component "praxis" -}}
    {{- $base = merge $base (dict "runAsUser" 100 "runAsGroup" 101) -}}
  {{- else if eq .component "postgresql" -}}
    {{- $base = merge $base (dict "runAsUser" 999 "runAsGroup" 999 "fsGroup" 999) -}}
  {{- else if eq .component "test" -}}
    {{- $base = merge $base (dict "runAsUser" 65532 "runAsGroup" 65532) -}}
  {{- else -}}
    {{- $base = merge $base (dict "runAsUser" 1001 "runAsGroup" 1001) -}}
  {{- end -}}
{{- end -}}
{{- $merged := merge (deepCopy (default dict .override)) $base -}}
{{- toYaml $merged -}}
{{- end }}
