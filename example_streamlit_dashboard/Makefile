run-local:
	python3 -m venv .venv && source .venv/bin/activate
	pip install -r requirements.txt
	export APP_ENV="local" && \
	export AUTH_DISABLED=true && \
	streamlit run ./dashboards/$(DASHBOARD)/app.py

build:
	docker build --build-arg DASHBOARD=$(DASHBOARD) -t $(DASHBOARD):latest .

run:
	docker run -d -p 8501:8501 \
		--name $(DASHBOARD) \
		-e AUTH0_DOMAIN="${AUTH0_DOMAIN}" \
		-e AUTH0_CLIENT_ID="${AUTH0_CLIENT_ID}" \
		-e AUTH0_CLIENT_SECRET="${AUTH0_CLIENT_SECRET}" \
		-e APP_BASE_URL="http://localhost:8501" \
		-e AUTH_DISABLED=true \
		-e APP_ENV="local" \
		$(DASHBOARD):latest

stop:
	docker rm -f $(DASHBOARD)

helm-install:
	helm install coat-mvp-dashboards \
        helm/coat-mvp-dashboards \
        --namespace my-web-application \
		--create-namespace \
        --values=helm/coat-mvp-dashboards/values-dev.yaml \
		--set app.deployment.dashboards.showback_report.image.repository=showback_report \
        --set app.deployment.dashboards.showback_report.image.tag=latest

helm-upgrade:
	helm upgrade coat-mvp-dashboards \
        helm/coat-mvp-dashboards \
        --install \
        --force \
		--server-side=false \
        --wait \
        --timeout 10m \
        --namespace my-web-application \
        --values=helm/coat-mvp-dashboards/values-dev.yaml \
		--set app.deployment.dashboards.showback_report.image.repository=showback_report \
        --set app.deployment.dashboards.showback_report.image.tag=latest

helm-uninstall:
	helm uninstall coat-mvp-dashboards --namespace my-web-application

kind_install:
	make build DASHBOARD=showback_report

	kind load docker-image showback_report:latest

	make helm-install

kind_upgrade:
	make build DASHBOARD=showback_report

	kind load docker-image showback_report:latest

	make helm-upgrade

	echo 'access the streamlit dashboard at http://localhost:32517/showback-report/'

push-dockerhub:
	docker build -t levgorbunov1/$(DASHBOARD):latest .
	docker login
	docker buildx build \
		--platform linux/amd64 \
		--build-arg DASHBOARD=$(DASHBOARD) \
		-t levgorbunov1/$(DASHBOARD):latest \
		--push .

helm-install-dockerhub:
	helm install coat-mvp-dashboards \
        helm/coat-mvp-dashboards \
        --namespace my-web-application \
		--create-namespace \
        --values=helm/coat-mvp-dashboards/values-dev.yaml \
		--set app.deployment.dashboards.showback_report.image.repository=levgorbunov1/showback_report \
        --set app.deployment.dashboards.showback_report.image.tag=latest

install_app_dockerhub:
	make push-dockerhub DASHBOARD=showback_report

	make helm-install-dockerhub
