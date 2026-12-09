create-cluster:
	kind create cluster --config ./manifests/cluster/cluster-config.yaml

	kubectl apply -f ./manifests/cluster/namespaces.yaml

	make install-jenkins

delete-cluster:
	kind delete cluster

install-jenkins:
	helm install my-jenkins charts/jenkins \
		--set namespaceOverride=my-jenkins \
		--set controller.serviceType=NodePort

upgrade-jenkins:
	helm upgrade my-jenkins charts/jenkins \
		--set namespaceOverride=my-jenkins \
		--set controller.serviceType=NodePort

get-admin-password:
	kubectl exec -n my-jenkins -it my-jenkins-0 -c jenkins -- /bin/cat /run/secrets/additional/chart-admin-password && echo

install-gitlab-helm-dependencies:
	helm repo add traefik https://helm.traefik.io/traefik || true
	helm repo add haproxy https://haproxytech.github.io/helm-charts || true
	helm repo add jetstack https://charts.jetstack.io || true
	helm repo add prometheus-community https://prometheus-community.github.io/helm-charts || true
	helm repo add gitlab https://charts.gitlab.io || true
	helm repo add gitlab-ai-gateway https://gitlab.com/api/v4/projects/gitlab-org%2fcharts%2fai-gateway-helm-chart/packages/helm/devel || true
	helm repo update
	cd ./charts/gitlab && helm dependency build

install-gitlab-helm:
	helm install my-gitlab ./charts/gitlab \
		-f manifests/overrides/gitlab/gitlab-local-values.yaml \
		-n my-gitlab

install-gitlab:
	make install-gitlab-helm-dependencies

	make install-gitlab-helm

upgrade-gitlab:
	make install-gitlab-helm-dependencies

	helm upgrade my-gitlab ./charts/gitlab \
		-f manifests/overrides/gitlab/gitlab-local-values.yaml \
		-n my-gitlab
