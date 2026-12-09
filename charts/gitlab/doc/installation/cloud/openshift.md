---
stage: Developer Experience
group: Application Lifecycle
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
title: Preparing OpenShift resources for the GitLab chart
---

{{< details >}}

- Tier: Free, Premium, Ultimate
- Offering: GitLab Self-Managed

{{< /details >}}

To deploy GitLab on OpenShift, use the [GitLab Operator](https://docs.gitlab.com/operator/).

## Creating the OpenShift cluster

Prerequisites:

- Install the OpenShift CLI (`oc`).
- Use an OpenShift release covered by the
  [OpenShift release support policy](../../architecture/decisions.md#openshift-release-support-policy).

For the most up to date instructions, follow the Red Hat
[OpenShift Container Platform documentation](https://docs.redhat.com/en/documentation/openshift_container_platform/)
to install a cluster on your platform.

## Next steps

When the cluster is up and running, you can continue [installing GitLab](https://docs.gitlab.com/operator/installation/).

## Resources

- [`openshift-installer` source code](https://github.com/openshift/installer)
- [`oc` source code](https://github.com/openshift/oc)
- [`openshift-installer` and `oc` packages](https://mirror.openshift.com/pub/openshift-v4/clients/ocp/)
