---
stage: Developer Experience
group: Application Lifecycle
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
title: Using the NGINX chart
ignore_in_report: true
---

{{< details >}}

- Tier: Free, Premium, Ultimate
- Offering: GitLab Self-Managed

{{< /details >}}

> [!warning]
> The bundled NGINX Ingress chart was [deprecated](https://docs.gitlab.com/update/deprecations/#support-for-nginx-ingress-haproxy-and-traefik-charts)
> in GitLab 18.9 and is planned for removal in GitLab 20.0. This change is a breaking change.
> Upstream NGINX Ingress doesn't receive security patches after March 2026.
> Since GitLab 19.0, the bundled NGINX Ingress is disabled by default.
>
> Before you upgrade to GitLab 20.0, migrate to the [bundled Envoy Gateway](../envoygateway/_index.md) or an
> [external Ingress controller](../../advanced/external-ingress/_index.md).
> If your instance still runs GitLab 18.x, upgrade to 19.x with NGINX Ingress enabled first, and migrate
> to Gateway API afterwards. For details, see
> [When to migrate](../../installation/migration/envoy_gateway_migration.md#when-to-migrate).

The GitLab chart bundles an optional NGINX deployment to use as an Ingress controller. Not all
Kubernetes providers natively support the NGINX [Ingress](https://kubernetes.io/docs/concepts/services-networking/ingress/#tls).

> [!note]
>
> - The GitLab NGINX chart is a fork of the upstream NGINX Helm chart.
>   See [Adjustments to the NGINX fork](#adjustments-to-the-nginx-fork)
>   for details on what was modified in our fork.
> - Only one `global.hosts.domain` value is possible. Support for multiple
>   domains is being tracked in
>   [issue 3147](https://gitlab.com/gitlab-org/charts/gitlab/-/issues/3147).

## Configuring NGINX

See [NGINX chart documentation](https://gitlab.com/gitlab-org/charts/gitlab/blob/master/charts/nginx-ingress/README.md#configuration)
for configuration details.

### Global settings

We share some common global settings among our charts. See the [Globals Documentation](../globals.md)
for common configuration options, such as GitLab and Registry hostnames.

## Configure hosts using the Global settings

The hostnames for the GitLab Server and the Registry Server can be configured using
our [Global settings](../globals.md) chart.

## Controller image

{{< history >}}

- [Changed](https://gitlab.com/gitlab-org/charts/gitlab/-/merge_requests/5657) in GitLab Helm chart 10.7.0
  to an image built from the Chainguard fork of NGINX Ingress. Also backported to GitLab Helm chart 10.4.13, 10.5.11,
  and 10.6.3.

{{< /history >}}

The bundled NGINX Ingress uses the controller image that
[GitLab Ingress NGINX](https://gitlab.com/gitlab-org/cloud-native/charts/gitlab-ingress-nginx) builds from the
[Chainguard fork of NGINX Ingress](https://github.com/chainguard-forks/ingress-nginx). The fork continues the
retired upstream project with security fixes. Earlier chart versions use the upstream image, or for UBI and FIPS
an image built from upstream, which did not receive security fixes.

The image is `registry.gitlab.com/gitlab-org/cloud-native/charts/gitlab-ingress-nginx/controller:v1.15.19-gitlab.0`.
The UBI and FIPS images use the `-ubi` and `-fips` tag suffixes. For these images, set `digest: ""` for both
`nginx-ingress` and `nginx-ingress-geo`, as `examples/ubi/values.yaml` and `examples/fips/values.yaml` do.
The chart adds the suffix to the tag, but not to the digest of the default image.

Compared to earlier chart versions:

- The default image keeps NGINX 1.27.1 and adds NGINX security fixes.
- The UBI and FIPS images update from NGINX 1.25.5 to NGINX 1.27.1, with ModSecurity 3.0.14 and OWASP CRS 4.22.0.
- The default and UBI images support `linux/amd64` and `linux/arm64`, and the FIPS image supports `linux/amd64`.
  The UBI image adds `linux/arm64`, and the default image no longer supports `linux/arm/v7`.

To get the image, upgrade to GitLab Helm chart 10.7.0 or later, or to 10.4.13, 10.5.11, 10.6.3, or a later patch
release of these versions.

### Use the image with earlier chart versions

GitLab Helm chart 9.11 to 10.3 bundle the same NGINX Ingress chart version and can use the image.
Set the image in your values:

```yaml
nginx-ingress:
  controller:
    image:
      registry: registry.gitlab.com
      image: gitlab-org/cloud-native/charts/gitlab-ingress-nginx/controller
      tag: v1.15.19-gitlab.0
      digest: "sha256:89db1364505604b1165f7ece384bbc24073a38d67aaa640727a4450c203677a4"
```

- The digest in this example is the digest of the default image. Always set `digest`. Otherwise, the
  chart adds the digest of the previous image, and the image can't be pulled.
- For the UBI and FIPS images, keep `global.image.tagSuffix` set to `-ubi` or `-fips`, and set
  `digest: ""`. The chart adds the suffix to the tag, but not to the digest. With the digest of the
  default image, the controller would run the default image instead of the UBI or FIPS image.
- If you use the [Geo controller](#gitlab-geo), set the same values under `nginx-ingress-geo`.

GitLab Helm chart 9.10 and earlier bundle an earlier NGINX Ingress chart version, which the image is not
tested with. Upgrade to GitLab Helm chart 9.11 or later first.

## GitLab Geo

A second NGINX subchart is bundled and preconfigured for GitLab Geo traffic,
which supports the same settings as the default controller. The controller can be
enabled with `nginx-ingress-geo.enabled=true`.

This controller is configured to not modify any incoming `X-Forwarded-*` headers.
Make sure to do the same if you want to use a different provider for Geo traffic.

The default controller value (`nginx-ingress-geo.controller.ingressClassResource.controllerValue`)
is set to `k8s.io/nginx-ingress-geo` and the IngressClass name to `{ReleaseName}-nginx-geo`
to avoid interference with the default controller. The IngressClass name can be overridden
with `global.geo.ingressClass`.

The custom header handling is only required for primary Geo sites to handle traffic
forwarded from secondary sites. It only needs to be used on secondaries if the
site is about to be promoted to a primary.

Note, that changing the IngressClass during a failover will cause the other controller
to handle incoming traffic. Since the other controller has a different loadbalancer IP
assigned, this may require additional changes to your DNS configuration.

This can be avoided by enabling the Geo Ingress controller on all Geo sites and
by configuring default and extra webservice Ingresses to use the associated
IngressClass (`useGeoClass=true`).

## Annotation value word blocklist

{{< history >}}

- Introduced in [GitLab Helm chart 6.6](https://gitlab.com/gitlab-org/charts/gitlab/-/merge_requests/2713).

{{< /history >}}

In situations where cluster operators need greater control over the generated
NGINX configuration, the NGINX Ingress allows for [configuration snippets](https://kubernetes.github.io/ingress-nginx/examples/customization/configuration-snippets/)
which inserts "snippets" of raw NGINX configuration not addressed by the
standard annotations and ConfigMap entries.

The drawback of these configuration snippets is that it allows cluster
operators to deploy Ingress objects that include LUA scripting and similar
configurations that can compromise the security of your GitLab installation
and the cluster itself, including exposing serviceaccount tokens and secrets.

See [CVE-2021-25742](https://nvd.nist.gov/vuln/detail/CVE-2021-25742) and
[this upstream issue](https://github.com/kubernetes/kubernetes/issues/126811)
for additional details.

In order to mitigate CVE-2021-25742 in Helm chart deployments of GitLab - we
set an [annotation-value-word-blocklist](https://gitlab.com/gitlab-org/charts/gitlab/-/blob/v6.6.0/values.yaml#L836)
using the [suggested settings from the `nginx-ingress` community](https://kubernetes.github.io/ingress-nginx/user-guide/nginx-configuration/configmap/#annotation-value-word-blocklist)

If you are making use of configuration snippets in your GitLab Ingress
configuration, or are using GitLab NGINX Ingress Controller with third-party
Ingress objects that use configuration snippets, you may experience `404`
errors when trying to visit your GitLab third-party domains and "invalid word"
errors in your `nginx-controller` logs. In that case, review and adjust your
`nginx-ingress.controller.config.annotation-value-word-blocklist` setting.

See also ["Invalid Word" errors in the `nginx-controller` logs and `404` errors in our chart troubleshooting docs](../../troubleshooting/_index.md#invalid-word-errors-in-the-nginx-controller-logs-and-404-errors).

## Adjustments to the NGINX fork

> [!note]
> Our [fork](https://gitlab.com/gitlab-org/charts/gitlab/tree/master/charts/nginx-ingress) of the NGINX chart was pulled from
> [GitHub](https://github.com/kubernetes/ingress-nginx).

The following adjustments were made to the NGINX fork:

- Support a external TCP ConfigMap to expose GitLab Shell for SSH.
- Various changes to support global chart configuration, such as HPA or PDB values.
- Do not use new selector labels to avoid breaking on upgrades.
- Various changes to template some settings, required for GitLab Geo setups with a unified URL.

Check the [source directory](https://gitlab.com/gitlab-org/charts/gitlab/-/tree/master/scripts/nginx-patches) for all
patches applied to the fork.
