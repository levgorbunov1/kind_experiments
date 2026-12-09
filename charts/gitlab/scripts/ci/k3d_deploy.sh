#!/bin/bash
# Deploy GitLab chart to a k3d cluster and write the VARIABLES_FILE consumed
# by downstream spec/QA steps within the same job.

source scripts/ci/autodevops.sh
source scripts/ci/k3d.sh

echo "CI_COMMIT_SHORT_SHA=${CI_COMMIT_SHORT_SHA}"
echo "HOST_SUFFIX=${HOST_SUFFIX}"
echo "KUBE_INGRESS_BASE_DOMAIN=${KUBE_INGRESS_BASE_DOMAIN}"
echo "VARIABLES_FILE=${VARIABLES_FILE}"
echo "KUBE_NAMESPACE=${KUBE_NAMESPACE}"
echo "NAMESPACE=${NAMESPACE}"
echo "K3D_K8S_IMAGE=${K3D_K8S_IMAGE}"

mkdir -p "$(dirname "${VARIABLES_FILE}")"

# The cert-manager/Pebble HTTPS path covers Gateway API and the externally
# managed Traefik Ingress. Force k3d NGINX Ingress deployments back to HTTP so
# k3d_nginx keeps working with the review-specs template defaults: the bundled
# NGINX Ingress controller is deprecated, removal announced for 20.0.
if use_nginx_ingress && [ "$(external_protocol)" = "https" ]; then
  echo "k3d NGINX Ingress deployments do not support the cert-manager HTTPS path; using HTTP"
  export EXTERNAL_PROTOCOL=http
  export DEPLOY_PEBBLE=false
fi

deploy_external_components
deploy
wait_for_deploy

if ! use_ingress; then
  # Wait for ClientTrafficPolicy resources to be reconciled by the Envoy Gateway
  # controller before running tests.  Without this, there is a race where tests
  # start before the escaped-slash policy takes effect, causing 307/404 errors on
  # API paths that include %2F (e.g. root%2Fproject).
  wait_for_client_traffic_policies
fi

# On HTTPS deployments, prove the cert-manager integration before handing over
# to the test steps: ACME Issuer Ready, Certificates issued via HTTP-01 against
# Pebble, and the served certificates chain to Pebble's issuing root.
if [ "$(external_protocol)" = "https" ]; then
  ./scripts/ci/verify_certmanager.sh
fi

write_variables_file
