#!/bin/bash
# Helpers for the Caproni CI review environment.

CAPRONI_VERSION="4.58.0"
CAPRONI_DIR="scripts/ci/caproni"
# Caproni only looks for this name, next to caproni.yaml.
CAPRONI_LOCAL_CONFIG="${CAPRONI_DIR}/caproni.local.yaml"

# k3d, kubectl and helm come from k3d_install in the templates' before_script.
function caproni_install() {
  # Caproni's release assets name the architectures x86_64 and arm64.
  local caproni_arch
  case "$(uname -m)" in
    x86_64)  caproni_arch="x86_64" ;;
    aarch64) caproni_arch="arm64" ;;
    *) echo "Unsupported architecture: $(uname -m)"; exit 1 ;;
  esac

  if ! command -v caproni &>/dev/null; then
    local caproni_version="${CAPRONI_VERSION}"
    echo "Installing caproni v${caproni_version} (${caproni_arch})"
    curl -Lo /tmp/caproni.tgz \
      "https://gitlab.com/api/v4/projects/gitlab-org%2Fcaproni/packages/generic/caproni/${caproni_version}/caproni_${caproni_version}_Linux_${caproni_arch}.tar.gz"
    tar -xz -C /usr/local/bin -f /tmp/caproni.tgz caproni
    chmod +x /usr/local/bin/caproni
    echo "caproni $(caproni version) installed"
  else
    echo "caproni already available: $(caproni version)"
  fi
}

# The values files differ per job, so they can't be listed in caproni.yaml. Paths
# are absolute: Caproni resolves relative ones against CAPRONI_DIR.
function caproni_write_local_config() {
  local values_files f files=()

  values_files="$(gitlab_values_files)"
  while IFS= read -r f; do
    if [ ! -f "${f}" ]; then
      echo "ERROR: values file ${f} not found"
      return 1
    fi
    files+=("$(realpath "${f}")")
  done <<< "${values_files}"
  files+=("$(realpath "${CAPRONI_DIR}/values-gitlab.yaml")")

  printf 'deployers:\n  gitlab:\n    helm:\n      values_file:\n' > "${CAPRONI_LOCAL_CONFIG}"
  printf '        - "%s"\n' "${files[@]}" >> "${CAPRONI_LOCAL_CONFIG}"

  echo "Wrote ${CAPRONI_LOCAL_CONFIG}:"
  cat "${CAPRONI_LOCAL_CONFIG}"
}
