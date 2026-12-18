create-cluster:
	kind create cluster --config ./manifests/cluster/cluster-config.yaml

	kubectl apply -f ./manifests/cluster/namespaces.yaml

	make install-jenkins

	make deploy-gitlab-infra-dependencies NAMESPACE=my-gitlab

	make install-gitlab-helm

	make trust-gitlab-ca

	echo 'GitLab root password:'
	make get-gitlab-root-password

	echo 'access GitLab at https://gitlab.127.0.0.1.nip.io'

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

get-jenkins-admin-password:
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

deploy-gitlab-infra-dependencies:
	bash charts/gitlab/scripts/dev_dependencies.sh setup
	
install-gitlab-helm:
	helm install my-gitlab ./charts/gitlab \
		--set global.hosts.domain=127.0.0.1.nip.io \
		-f manifests/overrides/gitlab/dev-external.values.yaml \
		-f manifests/overrides/gitlab/values-base.yaml \
		-f manifests/overrides/gitlab/values-ssl.yaml \
		-n my-gitlab

upgrade-gitlab:
	helm upgrade my-gitlab ./charts/gitlab \
		--set global.hosts.domain=127.0.0.1.nip.io \
		-f manifests/overrides/gitlab/dev-external.values.yaml \
		-f manifests/overrides/gitlab/values-base.yaml \
		-f manifests/overrides/gitlab/values-ssl.yaml \
		-n my-gitlab

install-gitlab:
	make install-gitlab-helm-dependencies

	make install-gitlab-helm

trust-gitlab-ca:
	kubectl get secret my-gitlab-wildcard-tls-ca -n my-gitlab -ojsonpath='{.data.cfssl_ca}' | base64 --decode > gitlab.127.0.0.1.nip.io.ca.pem

	security add-trusted-cert -r trustRoot -k "$$HOME/Library/Keychains/login.keychain-db" gitlab.127.0.0.1.nip.io.ca.pem

get-gitlab-root-password:
	kubectl get secret my-gitlab-gitlab-initial-root-password -n my-gitlab -ojsonpath='{.data.password}' | base64 --decode && echo

eject-gitlab-creds:
	git credential reject <<EOF \
	protocol=https \
	host=gitlab.127.0.0.1.nip.io \
	EOF

build-load-jenkins-agent:
	docker build -t levgorbunov1/jenkins-inbound-agent:latest ./images/jenkins-agent

	kind load docker-image levgorbunov1/jenkins-inbound-agent:latest

docker-run-jenkins-agent:
	docker run -it --name jenkins-agent \
		--mount type=volume,src=certs,dst=/certs/client \
		-e DOCKER_HOST=tcp://localhost:2376 \
		-e DOCKER_CERT_PATH=/certs/client \
		-e DOCKER_TLS_VERIFY=1 \
		levgorbunov1/jenkins-inbound-agent:latest bash

doccker-run-dind-sidecar:
	docker run -d --name sidecar --privileged \
		--network container:jenkins-agent \
		--mount type=volume,src=certs,dst=/certs/client docker:dind