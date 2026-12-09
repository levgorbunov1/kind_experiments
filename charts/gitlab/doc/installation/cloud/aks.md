---
stage: Developer Experience
group: Application Lifecycle
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
title: Preparing AKS resources for the GitLab chart
---

{{< details >}}

- Tier: Free, Premium, Ultimate
- Offering: GitLab Self-Managed

{{< /details >}}

For a fully functional GitLab instance, you need a few resources before
deploying the GitLab chart to [Azure Kubernetes Service (AKS)](https://learn.microsoft.com/en-us/azure/aks/what-is-aks).

## Creating the AKS cluster

Prerequisites:

- Install the [prerequisites](../tools.md).
- Install the [Azure CLI](https://learn.microsoft.com/en-us/cli/azure/install-azure-cli?view=azure-cli-latest)
  and use it to [sign into Azure](https://learn.microsoft.com/en-us/cli/azure/get-started-with-azure-cli#how-to-sign-into-the-azure-cli).

Size the cluster to meet the [cluster requirements](_index.md#cluster-requirements).

For the most up to date instructions, follow Microsoft's
[AKS walkthrough](https://learn.microsoft.com/en-us/azure/aks/learn/quick-kubernetes-deploy-portal).

## External Access to GitLab

An external IP is required so that your cluster can be reachable. For the most up to date instructions, follow Microsoft's
[Create a static IP address](https://learn.microsoft.com/en-us/azure/aks/static-ip) guide.

## Next Steps

Continue with the [installation of the chart](../deployment.md) once you have
the cluster up and running, and the static IP and DNS entry ready.
