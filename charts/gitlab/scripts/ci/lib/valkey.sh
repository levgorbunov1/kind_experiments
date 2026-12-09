#!/bin/bash

# Valkey chart version. The values deploy_external_valkey sets must match it:
# chart 1.0 renamed dataStorage.* to persistence.* and valkeyConfig to
# extraConfig, and refuses the old keys. Consumers of this lib, such as the
# GitLab Operator, rely on this default.
VALKEY_CHART_VERSION="${VALKEY_CHART_VERSION:-1.0.0}"

# Deploy Valkey using the official Valkey helm chart into the same namespace
# as the GitLab namespace.
function deploy_external_valkey() {
  echo "Installing/upgrading external Valkey"

  # Create auth secret if it doesn't exist yet.
  kubectl get secret "$(valkey_auth_secret)" -n "${NAMESPACE}" &>/dev/null || \
    kubectl create secret generic "$(valkey_auth_secret)" -n "${NAMESPACE}" \
      --from-literal="$(valkey_auth_secret_key)"="$(valkey_password)"

  local chart
  chart="$(ensure_external_chart valkey https://valkey.io/valkey-helm/ valkey "${VALKEY_CHART_VERSION}" --version "${VALKEY_CHART_VERSION}")"

  helm upgrade --install "$(valkey_release_name)" "${chart}" \
    -n "${NAMESPACE}" \
    --set persistence.enabled=true \
    --set persistence.size=100Mi \
    --set persistence.keepOnUninstall=false \
    --set deploymentStrategy=Recreate \
    --set extraConfig="appendonly yes" \
    --set metrics.enabled=true \
    --set auth.enabled=true \
    --set auth.aclUsers.default.permissions="~* &* +@all" \
    --set auth.usersExistingSecret="$(valkey_auth_secret)" \
    $(valkey_openshift_values) \
    --hide-notes
}

function remove_external_valkey() {
    echo "Removing external Valkey"
    kubectl delete secret -n "${NAMESPACE}" "$(valkey_auth_secret)" --ignore-not-found
    helm uninstall "$(valkey_release_name)" -n "${NAMESPACE}" --wait --ignore-not-found
}

function valkey_password() {
  # Not `tr -dc ... </dev/urandom`: in a UTF-8 locale BSD tr (macOS) fails on /dev/urandom with
  # "Illegal byte sequence" and the password comes out empty. Same generator as cloudnativepg.sh.
  openssl rand -hex 16
}

function valkey_openshift_values() {
  if is_openshift_deployment; then
    echo "$(common_openshift_values) --set securityContext.runAsUser=null"
  fi
}
