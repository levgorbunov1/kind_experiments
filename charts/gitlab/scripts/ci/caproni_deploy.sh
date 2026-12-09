#!/bin/bash
# Caproni counterpart of k3d_create + k3d_deploy.sh, used when DEPLOY_DRIVER=caproni.

set -eo pipefail

source scripts/ci/autodevops.sh
source scripts/ci/k3d.sh
source scripts/ci/lib/caproni.sh

# Same nip.io domain as k3d_create: the job, the DinD daemon and in-cluster DNS must
# all resolve the GitLab and registry hosts.
docker_host_ip="$(k3d_docker_host_ip)"
export KUBE_INGRESS_BASE_DOMAIN="${docker_host_ip}.nip.io"

# caproni.yaml reads it as the release name, as on the k3d path.
GITLAB_RELEASE_NAME="$(gitlab_release_name)"
export GITLAB_RELEASE_NAME

echo "CI_COMMIT_SHORT_SHA=${CI_COMMIT_SHORT_SHA}"
echo "HOST_SUFFIX=${HOST_SUFFIX}"
echo "DOCKER_HOST_IP=${docker_host_ip}"
echo "KUBE_INGRESS_BASE_DOMAIN=${KUBE_INGRESS_BASE_DOMAIN}"
echo "KUBE_NAMESPACE=${KUBE_NAMESPACE}"
echo "NAMESPACE=${NAMESPACE}"
echo "K3D_K8S_IMAGE=${K3D_K8S_IMAGE}"
echo "GITLAB_RELEASE_NAME=${GITLAB_RELEASE_NAME}"
echo "VARIABLES_FILE=${VARIABLES_FILE}"

mkdir -p "$(dirname "${VARIABLES_FILE}")"

# Without --debug, Caproni hides the output of failed commands.
caproni_cmd=(caproni --debug --config-file "${CAPRONI_DIR}/caproni.yaml")

# Caproni also builds missing dependencies, but this reuses the CI cache keyed on Chart.lock.
echo "Ensuring chart dependencies..."
./scripts/ci/ensure_chart_deps.sh

prepare_values
caproni_write_local_config

# Cluster only: the CI Secrets and Pebble must exist before the chart installs, and
# Caproni has no pre-deploy hook.
echo "Creating the Caproni cluster..."
"${caproni_cmd[@]}" up --no-deploy

# Write the kubeconfig: the specs and k3d_collect_debug call kubectl directly.
"${caproni_cmd[@]}" set-kube-context --use
kubectl version --output=json
# Fail early: the feature specs skip silently when kubectl can't reach the cluster.
kubectl wait --for=condition=Ready nodes --all --timeout=120s

create_ci_secrets

if use_pebble; then
  deploy_pebble
fi

echo "Deploying through Caproni..."
"${caproni_cmd[@]}" deploy

wait_for_client_traffic_policies

if [ "$(external_protocol)" = "https" ]; then
  ./scripts/ci/verify_certmanager.sh
fi

write_variables_file

echo "Caproni environment ready at $(external_protocol)://gitlab-${HOST_SUFFIX}.${KUBE_INGRESS_BASE_DOMAIN}"
