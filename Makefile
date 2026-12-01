CHART_DIR := charts/enmaas
RELEASE   := enmaas

.PHONY: lint template template-all kubeconform clean

lint:
	helm lint $(CHART_DIR)
	helm lint $(CHART_DIR) -f examples/values-openai.yaml
	helm lint $(CHART_DIR) -f examples/values-anthropic.yaml
	helm lint $(CHART_DIR) -f examples/values-multi-provider.yaml
	helm lint $(CHART_DIR) -f examples/values-external-postgres.yaml
	helm lint $(CHART_DIR) -f examples/values-qos.yaml

template:
	helm template $(RELEASE) $(CHART_DIR)

template-all:
	helm template $(RELEASE) $(CHART_DIR) >/dev/null
	helm template $(RELEASE) $(CHART_DIR) -f examples/values-openai.yaml >/dev/null
	helm template $(RELEASE) $(CHART_DIR) -f examples/values-anthropic.yaml >/dev/null
	helm template $(RELEASE) $(CHART_DIR) -f examples/values-multi-provider.yaml >/dev/null
	helm template $(RELEASE) $(CHART_DIR) -f examples/values-external-postgres.yaml >/dev/null
	helm template $(RELEASE) $(CHART_DIR) -f examples/values-qos.yaml >/dev/null
	helm template $(RELEASE) $(CHART_DIR) -f examples/values-qos.yaml --set crds.install=true --set maasApi.clusterRole.enabled=true --set metering.partnerApi.existingSecret=enmaas-partner-api --set networkPolicy.monitoringNamespaceLabels.kubernetes\\.io/metadata\\.name=openshift-monitoring >/dev/null
	helm template $(RELEASE) $(CHART_DIR) --set routes.enabled=false --set ingress.enabled=true --set ingress.gateway.host=gateway.example.com --set ingress.dashboard.host=dashboard.example.com --set networkPolicy.enabled=true >/dev/null
	@echo "All template scenarios rendered cleanly."

kubeconform:
	helm template $(RELEASE) $(CHART_DIR) --set routes.enabled=false --set ingress.enabled=true --set ingress.gateway.host=gateway.example.com --set ingress.dashboard.host=dashboard.example.com | kubeconform -strict -summary -ignore-missing-schemas

clean:
	rm -rf dist *.tgz
