---
stage: Developer Experience
group: Application Lifecycle
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
title: Upgrade GitLab Helm chart instances
---

{{< details >}}

- Tier: Free, Premium, Ultimate
- Offering: GitLab Self-Managed

{{< /details >}}

Upgrade a GitLab Helm chart instance to a later version of GitLab.

## Prerequisites

Before upgrading a GitLab Helm chart instance:

1. Consult [information you need before you upgrade](https://docs.gitlab.com/update/plan_your_upgrade/).
1. Because GitLab Helm chart versions don't follow the same numbering as GitLab versions, see
   [version mappings](version_mappings.md) to find the GitLab Helm chart version you need.
1. See the [CHANGELOG](https://gitlab.com/gitlab-org/charts/gitlab/blob/master/CHANGELOG.md) corresponding to the
   specific release you want to upgrade to.
1. If you're upgrading from versions of the GitLab Helm chart version earlier than 8.x, see the
   [GitLab documentation archives](https://docs.gitlab.com/archives/) to access older versions of the documentation.
1. Perform a [backup](../backup-restore/_index.md).

## Upgrade a GitLab Helm chart instance

To upgrade a GitLab Helm chart instance:

1. Consider [turning on maintenance mode](https://docs.gitlab.com/administration/maintenance_mode/) during the upgrade
   to restrict users from write operations to help not disturb any workflows.
1. [Upgrade GitLab Runner](https://docs.gitlab.com/runner/install/) to the same version as your target GitLab version.
1. Extract your previously provided values:

   ```shell
   helm get values gitlab > gitlab.yaml
   ```

1. Decide on all the values you need to carry through as you upgrade. You should only keep a minimal set of values that
   you want to explicitly set and pass those during the upgrade process. You should otherwise rely on GitLab default
   values.

> [!warning]
> Do not use the `--reuse-values` flag when you upgrade the GitLab Helm chart.
> With this flag, Helm renders the new chart version with the default values of your current chart version.
> Defaults that changed in the new version are not applied, which can break components.
> Pass your values with `-f` as shown in the following steps, or use the `--reset-then-reuse-values` flag.
> This flag applies the defaults of the new chart version, then your previously provided values.

### Upgrade with zero downtime

Upgrade a live GitLab environment without taking it offline.

#### Requirements

The zero-downtime upgrade process requires:

- A multi-node GitLab Helm chart deployment with multiple replicas configured for Webservice and Sidekiq.
- Upgrade one minor release at a time. So from 18.0 to 18.1, not to 18.2. If you skip releases, database modifications might be run in the wrong sequence and leave the database schema in a broken state.
- A deployment that you upgrade with the `helm upgrade` command. The procedure runs its steps in a set order, but GitOps controllers such as Argo CD or Flux apply all chart changes in one sync by default. GitLab doesn't provide or test a way to run these steps through a GitOps controller.

#### Considerations

When considering a zero-downtime upgrade, be aware that:

- Gitaly on Kubernetes supports zero-downtime upgrades [through client retries](https://docs.gitlab.com/administration/settings/gitaly_timeouts/#gitaly-client-retries).
- Most of the time, you can safely upgrade from a patch release to the next minor release if the patch release is not the latest. For example, upgrading from 18.0.5 to 18.1.0 should be safe even if 18.0.6 exists. We do recommend you check the [version-specific upgrade](https://docs.gitlab.com/update/versions/) notes for the version you are upgrading to.
- Ensure your deployment has sufficient resources to run both old and new pods simultaneously during the rolling update. The amount of additional resources required depends on your maxSurge settings. For example, with maxSurge: 10%, you need 10% additional capacity for the new pods to use.

#### Recommended deployment settings

To ensure smooth rolling updates, the settings below are required to control the upgrade process and achieve zero downtime.

These settings are baseline recommendations. You will need to adjust them based on your deployment's resource availability, replica counts, and performance requirements. Ensure you have sufficient cluster resources to support the `maxSurge` setting, which temporarily creates additional pods during an upgrade.

> [!warning]
> If you have an existing GitLab deployment without these rolling update settings configured, you must apply them
> before attempting a zero-downtime upgrade. Applying these settings for the first time triggers a rolling
> restart of your pods, which may cause brief service interruptions.
>
> To minimize impact, apply these settings during a maintenance window before your planned upgrade. After configured,
> future upgrades can be performed with zero downtime.

  ```yaml
  global:
    extraEnv:
      BYPASS_SCHEMA_VERSION: true
  gitlab:
    webservice:
      deployment:
        strategy:
          type: RollingUpdate
          rollingUpdate:
            maxSurge: "10%"
            maxUnavailable: 0
        terminationGracePeriodSeconds: 60
    sidekiq:
      deployment:
        strategy:
          type: RollingUpdate
          rollingUpdate:
            maxSurge: "10%"
            maxUnavailable: 0
        terminationGracePeriodSeconds: 600
      timeout: 570
    gitlab-shell:
      deployment:
        strategy:
          type: RollingUpdate
          rollingUpdate:
            maxSurge: "10%"
            maxUnavailable: 0
        terminationGracePeriodSeconds: 60

  registry:
    deployment:
      strategy:
        type: RollingUpdate
        rollingUpdate:
          maxSurge: "10%"
          maxUnavailable: 0
      terminationGracePeriodSeconds: 60

  nginx-ingress:
    controller:
      updateStrategy:
        type: RollingUpdate
        rollingUpdate:
          maxSurge: "10%"
          maxUnavailable: 0
      terminationGracePeriodSeconds: 300
      minReadySeconds: 10
  ```

> [!note]
> Sidekiq stops after its `timeout`, not the grace period, and puts any unfinished jobs back on the queue to run again. Set `gitlab.sidekiq.timeout` to cover your longest running jobs, and `gitlab.sidekiq.deployment.terminationGracePeriodSeconds` higher than `gitlab.sidekiq.timeout` to give Sidekiq time to exit.

These settings ensure:

- At least one pod is always available during updates.
- New pods are brought up before old ones are terminated.
- Pods have time to gracefully shut down and drain connections.
- Pods are stable before being considered ready.

#### Serve assets of both versions

{{< history >}}

- Introduced in GitLab 19.7 (Charts 10.7).

{{< /history >}}

During the rolling update, Pods of the old and the new version run at the same time. Each Pod
only has the JavaScript and CSS assets of its own version. Without extra configuration, pages
can fail to load assets (`404`) until the rollout completes.

To prevent this, configure Workhorse to also serve the assets of the other version, with
[`workhorse.altAssets`](../charts/gitlab/webservice/_index.md#serve-assets-of-another-version).
The upgrade process below then has extra steps:

- Before the upgrade, Pods of the current version are restarted with the assets of the new version.
- During the upgrade, Pods of the new version start with the assets of the current version.

Choose the mode that fits your cluster:

```yaml
gitlab:
  webservice:
    workhorse:
      altAssets:
        enabled: true
        # copy works on all clusters. Use imageVolume on Kubernetes 1.35 or later
        # with a container runtime that supports image volumes.
        mode: copy
```

`workhorse.altAssets.version` changes on every upgrade, so set it on the command line as
shown in the steps below.

> [!note]
> The first step uses your current chart version, which must be 10.7 (GitLab 19.7) or later.
> If your current chart version is earlier than 10.7, skip that step. Pods of the new version
> still serve the assets of the current version, but Pods of the current version cannot
> serve the assets of the new version until they are replaced.

Only files under `/assets/` are served from the other version. Other static files, such as
error pages and emoji, are always served from the Pod's own version.

#### Upgrade process

> [!note]
> The deployment names used below are examples based on a default GitLab Helm chart installation. Deployment names may vary depending on your configuration, such as when deploying multiple Sidekiq queues.
>
> To find the correct deployment names for your installation:
>
> ```shell
> kubectl get deployments -lapp=webservice -n <namespace>
> kubectl get deployments -lapp=sidekiq -n <namespace>
> ```

To upgrade GitLab:

1. If you [serve assets of both versions](#serve-assets-of-both-versions), restart Webservice
   with the assets of the new version. Use your **current** chart version:

   ```shell
   helm upgrade gitlab gitlab/gitlab \
   --version <current GitLab Helm chart version> \
   -f values.yaml \
   --set gitlab.webservice.workhorse.altAssets.version=<new GitLab version>

   kubectl rollout status deployment/gitlab-webservice-default --timeout=15m
   ```

1. Pause deployments:

   ```shell
   kubectl rollout pause deployment/gitlab-webservice-default
   kubectl rollout pause deployment/gitlab-sidekiq-all-in-1-v2
   ```

1. Begin the upgrade to the new version:

   ```shell
   helm upgrade gitlab gitlab/gitlab \
   --version <GitLab Helm chart version> \
   -f values.yaml \
   --set gitlab.migrations.extraEnv.SKIP_POST_DEPLOYMENT_MIGRATIONS=true
   ```

   If you [serve assets of both versions](#serve-assets-of-both-versions), also add
   `--set gitlab.webservice.workhorse.altAssets.version=<GitLab version you upgrade from>`.

1. Wait for pre-migrations and upgrades to complete:

   ```shell
   kubectl get jobs -lrelease=gitlab,chart=migrations-<GitLab version> -n <namespace>
   kubectl wait --for=condition=complete job/<job name> --timeout=600s
   ```

1. Unpause deployments for Sidekiq:

   ```shell
   kubectl rollout resume deployment/gitlab-sidekiq-all-in-1-v2
   kubectl rollout status deployment/gitlab-sidekiq-all-in-1-v2 --timeout=15m
   ```

1. Unpause deployments for Webservice:

   ```shell
   kubectl rollout resume deployment/gitlab-webservice-default
   kubectl rollout status deployment/gitlab-webservice-default --timeout=15m
   ```

1. Run post-migrations:

   ```shell
   helm upgrade gitlab gitlab/gitlab \
   --version <GitLab Helm chart version> \
   -f values.yaml
   ```

   If you [serve assets of both versions](#serve-assets-of-both-versions), also add
   `--set gitlab.webservice.workhorse.altAssets.version=<GitLab version you upgrade from>`, with the same
   version as in the previous `helm upgrade`. Otherwise, the upgrade fails because
   `workhorse.altAssets.version` is not set.

1. Wait for post-migrations to complete:

   ```shell
   kubectl get jobs -lrelease=gitlab,chart=migrations-<GitLab version> -n <namespace>
   kubectl wait --for=condition=complete job/<job name> --timeout=600s
   ```

   > [!note]
   > Depending on your deployment, a `600s` wait time for the migrations to complete might not be enough. You can increase this timeout to fit your needs or periodically check up on the job to ensure it is complete before moving onto the next step.

### Upgrade with downtime

1. Perform the upgrade, with values extracted and reviewed in previous steps:

   ```shell
   helm upgrade gitlab gitlab/gitlab \
   --version <new version> \
   -f gitlab.yaml \
   --set gitlab.migrations.enabled=true \
   --set ...
   ```

   During a major database upgrade, you should set `gitlab.migrations.enabled` to `false`.
   Ensure that you explicitly set it back to `true` for future updates.

## After you upgrade

1. If enabled, [turn off maintenance mode](https://docs.gitlab.com/administration/maintenance_mode/#disable-maintenance-mode).
1. Run [upgrade health checks](https://docs.gitlab.com/update/plan_your_upgrade/#run-upgrade-health-checks).

## Related topics

1. [Zero downtime upgrades for Linux package installations](https://docs.gitlab.com/update/zero_downtime/)
1. [Upgrade paths](https://docs.gitlab.com/update/upgrade_paths/)
1. [GitLab upgrade notes](https://docs.gitlab.com/update/versions/)
