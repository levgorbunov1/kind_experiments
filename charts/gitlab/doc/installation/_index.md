---
stage: Developer Experience
group: Application Lifecycle
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
title: Installing GitLab by using Helm
---

{{< details >}}

- Tier: Free, Premium, Ultimate
- Offering: GitLab Self-Managed

{{< /details >}}

Install GitLab on Kubernetes by using the cloud native GitLab Helm chart.

Assuming you already have the [prerequisites](tools.md) installed and configured,
you can [deploy GitLab](deployment.md) with the `helm` command.

> [!note]
> The GitLab Helm chart requires external [PostgreSQL](../advanced/external-db/_index.md), [Redis](../advanced/external-redis/_index.md), and [object storage](../advanced/external-object-storage/_index.md).
> For production, see [plan your environment](#plan-your-environment).

For a production deployment, you should have strong working knowledge of Kubernetes.
This method of deployment has different management, observability, and concepts than traditional deployments.

If you don't need Kubernetes for your GitLab instance, see the other
[installation methods](https://docs.gitlab.com/install/).

## Container images

The GitLab Helm chart uses the [Cloud Native GitLab (CNG)](https://gitlab.com/gitlab-org/build/CNG)
container images to deploy GitLab.

External PostgreSQL, Redis, and object storage are required. Refer to the following documentation for
instructions on how to configure the chart to use external services.

1. [External Database](../advanced/external-db/_index.md)
1. [External Redis](../advanced/external-redis/_index.md)
1. [External Object Storage](../advanced/external-object-storage/_index.md)

## Configure the Helm chart to use external stateful data

Configure the chart to use your external PostgreSQL, Redis, and object storage services,
and external Gitaly if you run Gitaly outside the cluster.

### Plan your environment

Before you deploy to production, plan your environment's size and components:

- [Assess and plan deployment size](https://docs.gitlab.com/install/sizing/) to characterize your workload.
- [Installation requirements](https://docs.gitlab.com/install/requirements/) for component requirements,
  including the supported options for PostgreSQL and Redis.
- [Cloud services](https://docs.gitlab.com/install/cloud-services/) for supported managed services.

For example environment designs, see the [reference architectures](https://docs.gitlab.com/administration/reference_architectures/).

### Use Infrastructure as Code (IaC) and builder resources

GitLab develops Infrastructure as Code that is capable of configuring the combination of Helm charts and supplemental cloud infrastructure:

- [GitLab Environment Toolkit IaC](https://gitlab.com/gitlab-org/gitlab-environment-toolkit).
- [Implementation pattern: Provision GitLab cloud native hybrid on AWS EKS](https://docs.gitlab.com/solutions/cloud/aws/gitlab_instance_on_aws/):
  This resource provides a Bill of Materials tested with the GitLab Performance Toolkit,
  and uses the AWS Cost Calculator for budgeting.

## Zero downtime upgrades

Zero-downtime upgrades allow you to upgrade GitLab without service interruptions. To enable this capability, you must configure rolling update strategies during your initial installation. If you add these settings to an existing deployment later, it will trigger pod restarts and may cause brief downtime.

> [!warning]
> Achieving zero downtime as part of an upgrade is notably difficult for any distributed application. The documentation has been tested as given against our HA reference architectures and resulted in effectively no observable downtime. However, be aware your mileage may vary dependent on the specific system makeup.
>
> During the upgrade, users may temporarily experience UI inconsistencies or HTTP 404 errors for assets as requests route between pods running different versions, these issues typically resolve with a page refresh.

To configure your deployment for zero-downtime upgrades, be sure to include the rolling update settings from the [Recommended deployment settings](upgrade.md#recommended-deployment-settings).

For complete upgrade procedures, see the [Upgrade with zero downtime](upgrade.md#upgrade-with-zero-downtime) documentation.
