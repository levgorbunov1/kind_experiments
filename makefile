create-cluster:
	kind create cluster --config ./manifests/cluster-config.yaml -v 4 --retain

	kubectl apply -f ./manifests/jenkins-namespace.yaml

	sh ./scripts/install_jenkins.sh

delete-cluster:
	kind delete cluster