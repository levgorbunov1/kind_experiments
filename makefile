create-cluster:
	kind create cluster --config ./manifests/cluster-config.yaml

	make install-jenkins

delete-cluster:
	kind delete cluster

install-jenkins:
	kubectl apply -f ./manifests/jenkins-namespace.yaml

	helm install my-jenkins charts/jenkins \
		--set namespaceOverride=my-jenkins \
		--set controller.serviceType=NodePort

upgrade-jenkins:
	helm upgrade my-jenkins charts/jenkins \
		--set namespaceOverride=my-jenkins \
		--set controller.serviceType=NodePort

get-admin-password:
	kubectl exec -n my-jenkins -it my-jenkins-0 -c jenkins -- /bin/cat /run/secrets/additional/chart-admin-password && echo