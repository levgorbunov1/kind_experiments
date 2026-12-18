FROM jenkins/inbound-agent:3396.ve02b_5cde31b_2-5-jdk25

USER root

# Setup make and other dependencies
RUN apt-get update && apt-get install -y make ca-certificates curl gpg

# Setup Docker and buildx
RUN set -eux; \
	install -m 0755 -d /etc/apt/keyrings; \
	curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc; \
	chmod a+r /etc/apt/keyrings/docker.asc; \
	printf '%s\n' \
		'Types: deb' \
		'URIs: https://download.docker.com/linux/debian' \
		"Suites: $(. /etc/os-release && echo "$VERSION_CODENAME")" \
		'Components: stable' \
		'Signed-By: /etc/apt/keyrings/docker.asc' \
		> /etc/apt/sources.list.d/docker.sources; \
	apt-get update && apt-get install -y docker-ce-cli docker-buildx-plugin

# Setup Helm
RUN set -eux; \
	HELM_BUILDKITE_APT_KEY_ID="DDF78C3E6EBB2D2CC223C95C62BA89D07698DBC6"; \
	curl -fsSL https://packages.buildkite.com/helm-linux/helm-debian/gpgkey > "${TMPDIR:-/tmp}/helm.asc"; \
	if [ "$(gpg --import --import-options=show-only --with-colons "${TMPDIR:-/tmp}/helm.asc" | awk -F: '$1 == "fpr" {print $10}' | head -n 1)" != "${HELM_BUILDKITE_APT_KEY_ID}" ]; then \
		echo "ERROR: Unexpected Helm APT key ID"; \
		exit 1; \
	fi; \
	rm -f /etc/apt/sources.list.d/helm-stable-debian.list /usr/share/keyrings/helm.gpg; \
	install -m 0644 -Dt /etc/apt/keyrings/ "${TMPDIR:-/tmp}/helm.asc"; \
	printf '%s\n' \
		'Types: deb' \
		'URIs: https://packages.buildkite.com/helm-linux/helm-debian/any/' \
		'Suites: any' \
		'Components: main' \
		'Signed-By: /etc/apt/keyrings/helm.asc' \
		> /etc/apt/sources.list.d/helm-stable-debian.sources; \
	apt-get update && apt-get install -y helm; \
	helm version

USER jenkins