#!/bin/bash

set -e # Exit on first failure.

# Auto DevOps variables and functions
[[ "$TRACE" ]] && set -x


SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/helpers.sh"
source "$SCRIPT_DIR/lib/valkey.sh"
source "$SCRIPT_DIR/lib/cloudnativepg.sh"
source "$SCRIPT_DIR/lib/garage.sh"
source "$SCRIPT_DIR/lib/pebble.sh"
source "$SCRIPT_DIR/lib/traefik.sh"

PROJECT_ROOT="${SCRIPT_DIR}/../.."
VALUES_DIR="${PROJECT_ROOT}/.values"

function deploy_external_components() {
  assert_single_ingress_provider

  # Before everything else: the GitLab chart's IngressRouteTCP needs Traefik's
  # CRDs to already exist when it is templated.
  if use_traefik_ingress; then
    deploy_external_traefik
  fi

  deploy_external_valkey
  deploy_external_postgresql
  deploy_external_garage

  if use_pebble; then
    deploy_pebble
  fi
}

# The root password is set up front so tests know $ROOT_PASSWORD, and the license
# Secret is referenced by ci-license.values.yaml. Both must exist before the chart
# installs.
function create_ci_secrets() {
  kubectl create secret generic -n "${NAMESPACE}" "$(gitlab_release_name)-gitlab-initial-root-password" \
    --from-literal=password="$ROOT_PASSWORD" -o yaml --dry-run=client \
    | kubectl replace --force -f -

  kubectl create secret generic -n "${NAMESPACE}" "$(gitlab_release_name)-gitlab-license" \
    --from-literal=license="$QA_EE_ACTIVATION_CODE" -o yaml --dry-run=client \
    | kubectl replace --force -f -
}

# Prints the GitLab chart values files, one per line, in helm order (later wins).
# Callers read stdout as the file list, so progress messages go to stderr.
function gitlab_values_files() {
  if is_ci_deployment; then
    echo "${VALUES_DIR}/ci-base.values.yaml"
    echo "${VALUES_DIR}/ci-scale.values.yaml"
    echo "${VALUES_DIR}/ci-license.values.yaml"
    echo "ci.digests.yaml"
  fi

  if [ -n "${REVIEW_APPS_SENTRY_DSN}" ] && [ -n "${REVIEW_APPS_SENTRY_ENVIRONMENT}" ]; then
    echo "Sentry deployment detected" >&2
    echo "${VALUES_DIR}/sentry.values.yaml"
  fi

  # k3d has no pre-provisioned wildcard cert (unlike the GKE review apps that
  # the plain *-https values target): HTTPS k3d deployments use the -k3d
  # variant, where cert-manager issues certificates from the in-cluster
  # Pebble ACME server (scripts/ci/lib/pebble.sh). Gateway API and the
  # externally managed Traefik Ingress only: k3d NGINX Ingress deployments are
  # forced to HTTP in k3d_deploy.sh.
  local k3d_values_suffix=""
  if is_k3d_deployment && [ "$(external_protocol)" = "https" ]; then
    k3d_values_suffix="-k3d"
  fi

  if use_nginx_ingress; then
    echo "Exposing GitLab via NGINX Ingress in $(external_protocol) mode" >&2
    echo "${VALUES_DIR}/ingress-$(external_protocol).values.yaml"
  elif use_traefik_ingress; then
    echo "Exposing GitLab via externally managed Traefik Ingress in $(external_protocol) mode" >&2
    echo "${VALUES_DIR}/traefik-$(external_protocol)${k3d_values_suffix}.values.yaml"
  else
    echo "Exposing GitLab via Gateway API in $(external_protocol) mode" >&2
    echo "${VALUES_DIR}/gatewayapi-$(external_protocol)${k3d_values_suffix}.values.yaml"
  fi

  if is_k3d_deployment; then
    echo "${VALUES_DIR}/workspaces-k3d.values.yaml"
  fi

  # After ci-base.values.yaml, which sets installCertmanager: false.
  if use_pebble; then
    echo "${VALUES_DIR}/pebble-k3d.values.yaml"
  fi
}

function external_services_values_files() {
  echo "${VALUES_DIR}/external-valkey.values.yaml"
  echo "${VALUES_DIR}/external-postgresql.values.yaml"
  echo "${VALUES_DIR}/external-garage.values.yaml"
}

function deploy() {
  if [ -z "${NAMESPACE}" ]; then
    echo "Error: NAMESPACE is not set"
    exit 1
  fi

  "${SCRIPT_DIR}/ensure_chart_deps.sh"
  prepare_values

  if is_ci_deployment; then
    echo "CI deployment detected"
    create_ci_secrets
  fi

  local values_files values_args=() f
  values_files="$(gitlab_values_files)"
  values_files+=$'\n'"$(external_services_values_files)"
  while IFS= read -r f; do
    values_args+=(-f "${f}")
  done <<< "${values_files}"

  helm upgrade --install \
    --wait --timeout 900s \
    "${values_args[@]}" \
    --namespace="$NAMESPACE" \
    $HELM_EXTRA_ARGS \
    "$(gitlab_release_name)" \
    "${PROJECT_ROOT}"
}

function prepare_values() {
  mkdir -p "${VALUES_DIR}"

  for f in ./scripts/ci/values/gitlab-chart/*; do
    env \
      GITLAB_RELEASE_NAME="$(gitlab_release_name)" \
      VALKEY_RELEASE_NAME="$(valkey_release_name)" \
      VALKEY_AUTH_SECRET="$(valkey_auth_secret)" \
      VALKEY_AUTH_SECRET_KEY="$(valkey_auth_secret_key)" \
      CNPG_CLUSTER_HOST="$(cnpg_cluster_host)" \
      CNPG_CLUSTER_SECRET="$(cnpg_cluster_secret)" \
      CNPG_CLUSTER_REGISTRY_SECRET="$(cnpg_cluster_registry_secret)" \
      GARAGE_RELEASE_NAME="$(garage_release_name)" \
      WORKSPACES_HOST="$(workspaces_host)" \
        envsubst < "$f" > "${VALUES_DIR}/$(basename $f)"
  done
}

function check_kas_status() {
  iteration=0
  kasState=""

  while [ "${kasState[1]}" != "Running" ]; do
    if [ $iteration -eq 0 ]; then
      echo ""
      echo -n "Waiting for KAS deploy to complete.";
    else
      echo -n "."
    fi

    iteration=$((iteration+1))
    kasState=($(kubectl get pods -n "$NAMESPACE" -lrelease=$(gitlab_release_name),app=kas | awk '{print $3}'))
    sleep 5;
  done
}

function wait_for_deploy {
  iteration=0

  # Watch for a `webservice` Pod to come online.
  webserviceState=0
  while [ "$webserviceState" -lt 2 ]; do
    # This will always return at least one line, `NAME`
    webserviceState=($(kubectl get pods -n "$NAMESPACE" -lrelease=$(gitlab_release_name),app=webservice --field-selector status.phase=Running -o=custom-columns=NAME:.metadata.name | wc -l))
    if [ $iteration -eq 0 ]; then
      echo -n "Waiting for deploy to complete.";
    else
      echo -n "."
    fi
    sleep 5;
  done

  check_kas_status

  echo ""
}

function wait_for_toolbox() {
  kubectl wait pods -n "${NAMESPACE}" -l app=toolbox,release="$(gitlab_release_name)" --for condition=Ready --timeout=60s
}

function get_qa_revision() {
  wait_for_toolbox >/dev/null
  toolbox_pod=$(kubectl get pods -lrelease="$(gitlab_release_name)",app=toolbox -o custom-columns=":metadata.name" --no-headers | tr -d '[:space:]')
  kubectl exec -n "${NAMESPACE}" "${toolbox_pod}" -ic toolbox -- cat /srv/gitlab/REVISION
}

# Reads the full GitLab version string (e.g. "19.0.4-ee") from the toolbox pod.
# Used on stable branches where version-tagged QA images are preserved,
# unlike short-lived REVISION-tagged images which may be cleaned up.
function get_qa_version() {
  wait_for_toolbox >/dev/null
  toolbox_pod=$(kubectl get pods -lrelease="$(gitlab_release_name)",app=toolbox -o custom-columns=":metadata.name" --no-headers | tr -d '[:space:]')
  kubectl exec -n "${NAMESPACE}" "${toolbox_pod}" -ic toolbox -- cat /srv/gitlab/VERSION | tr -d '[:space:]'
}

function create_admin_pat() {
  wait_for_toolbox >/dev/null
  local toolbox_pod runner_output token
  toolbox_pod=$(kubectl get pods -n "${NAMESPACE}" -lrelease="$(gitlab_release_name)",app=toolbox -o custom-columns=":metadata.name" --no-headers | tr -d '[:space:]')
  runner_output=$(kubectl exec -n "${NAMESPACE}" "${toolbox_pod}" -ic toolbox -- \
    gitlab-rails runner "
      u = User.find_by_username('root')
      t = u.personal_access_tokens.create!(
        name: 'k3d-qa-admin',
        scopes: [:api],
        expires_at: 1.day.from_now
      )
      puts t.token
    " 2>&1)
  # GitLab 17+ PAT tokens include a routing suffix with dots, e.g. glpat-xxx.01.yyy
  # Match the full token including dots to avoid truncating it.
  token=$(echo "${runner_output}" | grep -oE 'glpat-[A-Za-z0-9._-]+')
  if [ -z "${token}" ]; then
    echo "create_admin_pat: ERROR: no glpat- token found in runner output" >&2
    echo "${runner_output}" >&2
    return 1
  fi
  echo "${token}"
}

# NOTE: `kubectl wait --for=condition=Accepted` cannot work here because
# ClientTrafficPolicy uses Gateway API PolicyStatus, which reports conditions
# under .status.ancestors[].conditions — not at the top-level .status.conditions
# that kubectl wait inspects.  We poll the ancestor conditions directly instead.
function wait_for_client_traffic_policies() {
  local deadline result lines all_accepted name statuses
  echo "Waiting for ClientTrafficPolicy reconciliation (up to 120s)..."
  deadline=$(( $(date +%s) + 120 ))
  result="timeout"
  while [ "$(date +%s)" -lt "${deadline}" ]; do
    # One call per iteration: emit "<name>\t<Accepted statuses for that policy>"
    # per line, so a policy whose .status.ancestors isn't populated yet is
    # judged on its own line rather than silently vanishing from a flattened
    # cross-policy list (which could let one accepted policy mask another
    # that has no status at all).
    lines=$(kubectl get clienttrafficpolicies.gateway.envoyproxy.io \
      -n "${NAMESPACE}" \
      -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{range .status.ancestors[*]}{.conditions[?(@.type=="Accepted")].status}{" "}{end}{"\n"}{end}' \
      2>/dev/null || true)
    if [ -z "${lines}" ]; then
      result="none"
      break
    fi
    all_accepted=true
    while IFS=$'\t' read -r name statuses; do
      [ -z "${name}" ] && continue
      if [ -z "${statuses}" ] || echo "${statuses}" | tr ' ' '\n' | grep -qv '^True$\|^$'; then
        all_accepted=false
        break
      fi
    done <<< "${lines}"
    [ "${all_accepted}" = true ] && { result="accepted"; break; }
    sleep 5
  done
  case "${result}" in
    accepted) echo "ClientTrafficPolicy accepted." ;;
    none) echo "No ClientTrafficPolicy resources found; skipping reconciliation wait." ;;
    *) echo "Warning: ClientTrafficPolicy not yet accepted — proceeding anyway." ;;
  esac
}

# Appends to ${VARIABLES_FILE}, which the spec and QA steps source. Returns 1 if no
# admin token could be created.
function write_variables_file() {
  local admin_pat
  echo "export GITLAB_RELEASE_NAME=$(gitlab_release_name)"                          >> "${VARIABLES_FILE}"
  echo "export GITLAB_URL=gitlab-${HOST_SUFFIX}.${KUBE_INGRESS_BASE_DOMAIN}"        >> "${VARIABLES_FILE}"
  echo "export GITLAB_ROOT_DOMAIN=${HOST_SUFFIX}.${KUBE_INGRESS_BASE_DOMAIN}"       >> "${VARIABLES_FILE}"
  echo "export REGISTRY_URL=registry-${HOST_SUFFIX}.${KUBE_INGRESS_BASE_DOMAIN}"    >> "${VARIABLES_FILE}"
  echo "export WORKSPACES_HOST=$(workspaces_host)"                                  >> "${VARIABLES_FILE}"
  # On stable branches, use VERSION (e.g. 19.0.4-ee) — those image tags are preserved
  # by the release pipeline. On master/feature branches, use REVISION (short SHA).
  if [[ "${CI_COMMIT_BRANCH}" =~ -stable$ ]] || [[ "${CI_MERGE_REQUEST_TARGET_BRANCH_NAME}" =~ -stable$ ]]; then
    echo "export QA_GITLAB_VERSION=$(get_qa_version)"                               >> "${VARIABLES_FILE}"
  else
    echo "export QA_GITLAB_REVISION=$(get_qa_revision)"                             >> "${VARIABLES_FILE}"
  fi
  echo "export PROTOCOL=$(external_protocol)"                                       >> "${VARIABLES_FILE}"

  admin_pat=$(create_admin_pat)
  if [ -z "${admin_pat}" ]; then
    echo "ERROR: create_admin_pat returned empty — cannot proceed without admin token"
    return 1
  fi
  # The CI/CD GITLAB_QA_ADMIN_ACCESS_TOKEN belongs to the shared vcluster instance;
  # export the fresh PAT as GITLAB_ADMIN_TOKEN so the QA job can re-export it.
  echo "export GITLAB_ADMIN_TOKEN=${admin_pat}"                                     >> "${VARIABLES_FILE}"
}
