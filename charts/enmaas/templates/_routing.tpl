{{/*
The overlay's semantic projection has fixed ASCII object keys, string values,
and arrays (no numbers). Go's sorted-key raw JSON matches RFC 8785 for this
shape after restoring U+2028/U+2029. Match only odd runs of backslashes so
literal "\\u2028" strings remain literal. Two passes cover adjacent escapes.
*/}}
{{- define "enmaas.routingCanonicalJSON" -}}
{{- $json := mustToRawJson . -}}
{{- range $unused := until 2 -}}
  {{- $json = regexReplaceAll `(^|[^\\])((\\\\)*)\\u2028` $json (printf "${1}${2}%c" 8232) -}}
  {{- $json = regexReplaceAll `(^|[^\\])((\\\\)*)\\u2029` $json (printf "${1}${2}%c" 8233) -}}
{{- end -}}
{{- $json -}}
{{- end -}}

{{/*
Praxis overlay v1. The semantic projection intentionally excludes generated_at.
Helm provides no persistent rendering timestamp or Kubernetes source UID, so
provenance uses an explicit epoch sentinel and an opaque Helm release identity.
Neither participates in the semantic digest. Keep rendering deterministic.
*/}}
{{- define "enmaas.routingEnvelope" -}}
{{- $root := .root -}}
{{- $overlay := .overlay -}}
{{- $semantic := pick $overlay "candidates" "local_site" "network" "selection_policy" -}}
{{- $digest := include "enmaas.routingCanonicalJSON" $semantic | sha256sum -}}
{{- $scope := dict "network" $overlay.network "gateway" (include "enmaas.componentName" (dict "root" $root "component" "praxis")) "namespace" $root.Release.Namespace "local_site" $overlay.local_site -}}
{{- $provenance := dict "producer" "enmaas-helm" "producer_version" $root.Chart.Version "source_name" $overlay.network "source_uid" (printf "helm:%s/%s" $root.Release.Namespace $root.Release.Name) "source_generation" (max 1 $root.Release.Revision) "rendered_at" "1970-01-01T00:00:00Z" -}}
{{- dict "schema_version" "1.0.0" "revision" (dict "kind" "content_addressed" "algorithm" "sha256" "value" $digest) "content_digest" (dict "algorithm" "sha256" "value" $digest) "scope" $scope "provenance" $provenance "overlay" $overlay | mustToRawJson -}}
{{- end -}}
