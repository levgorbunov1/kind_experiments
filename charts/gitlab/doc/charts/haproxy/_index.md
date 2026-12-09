---
stage: Developer Experience
group: Application Lifecycle
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
title: Using HAProxy
ignore_in_report: true
---

{{< details >}}

- Tier: Free, Premium, Ultimate
- Offering: GitLab Self-Managed

{{< /details >}}

> [!warning]
> The bundled HAProxy chart was [deprecated](https://docs.gitlab.com/update/deprecations/#support-for-nginx-ingress-haproxy-and-traefik-charts)
> in GitLab 18.9 and is planned for removal in GitLab 20.0. This change is a breaking change.
>
> Before you upgrade to GitLab 20.0, migrate to the [bundled Envoy Gateway](../envoygateway/_index.md) or
> deploy HAProxy as an [external Ingress controller](../../advanced/external-ingress/_index.md).

The GitLab chart bundles the [HAProxy Helm Chart](https://github.com/haproxytech/helm-charts/tree/main/kubernetes-ingress)
as an optional Ingress controller. The bundled HAProxy chart is disabled by default. Since GitLab 19.0, the chart
defaults to Gateway API with the [bundled Envoy Gateway](../envoygateway/_index.md).

HAProxy supports Git over SSH and offers [FIPS compliance](#fips-compliant-haproxy).

## Configuring HAProxy

See the [HAProxy Helm chart documentation](https://www.haproxy.com/documentation/kubernetes-ingress/enterprise/configuration-reference/)
or the [Helm values file](https://github.com/haproxytech/helm-charts/blob/main/kubernetes-ingress/values.yaml).
for configuration details.

See the [HAProxy example configuration](https://gitlab.com/gitlab-org/charts/gitlab/-/blob/master/examples/values-haproxy-ingress.yaml)
for detailed YAML for values tested with the GitLab Helm Charts.

### Global Settings

We share some common global settings among our charts. See the [Global Ingress documentation](../globals.md#configure-ingress-settings)
for common configuration options, such as GitLab and Registry hostnames.

### FIPS-compliant HAProxy

[HAProxy Enterprise](https://www.haproxy.com/products/haproxy-enterprise-kubernetes-ingress-controller) provides FIPS compliance.
Note that HAProxy Enterprise requires a license.

Following are links for more information on HAProxy Enterprise:

- [HAProxy Enterprise landing page](https://www.haproxy.com/products/haproxy-enterprise)
- [HAProxy FIPS compliance blog post](https://www.haproxy.com/blog/become-fips-compliant-with-haproxy-enterprise-on-red-hat-enterprise-linux-8)
- [Certified OpenShift Operator](https://catalog.redhat.com/en/software/container-stacks/detail/5ec3f9fc110f56bd24f2dd57)
- [How to use an image from a private registry](https://github.com/haproxytech/helm-charts/blob/kubernetes-ingress-1.22.0/haproxy/README.md#installing-from-a-private-registry)
- [How to find the HAProxy Enterprise image](https://www.haproxy.com/documentation/haproxy-enterprise/getting-started/installation/docker/)
