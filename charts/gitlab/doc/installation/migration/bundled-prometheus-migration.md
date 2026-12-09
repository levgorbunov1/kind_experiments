---
stage: Developer Experience
group: Application Lifecycle
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
title: Migrate from the bundled Prometheus chart
---

{{< details >}}

- Tier: Free, Premium, Ultimate
- Offering: GitLab Self-Managed

{{< /details >}}

The GitLab chart installs the [Prometheus community chart](https://github.com/prometheus-community/helm-charts/tree/main/charts/prometheus)
by default (`prometheus.install: true`). Migrate the bundled Prometheus to a Prometheus that you
manage outside the GitLab release.

GitLab does not read metrics from the bundled Prometheus. You must migrate only the tools that
query the bundled Prometheus, for example:

- Dashboards and alerts.
- KEDA `ScaledObjects` that use a `prometheus` trigger.
- Horizontal Pod Autoscalers that use custom metrics through `prometheus-adapter`.

## Before you begin

Before you migrate from the bundled Prometheus:

1. Check that your release uses the bundled Prometheus:

   ```shell
   kubectl get deployment <RELEASE>-prometheus-server -n <NAMESPACE>
   ```

1. List the tools that query `http://<RELEASE>-prometheus-server.<NAMESPACE>.svc`. Check your values
   for `keda.triggers` and `hpa.customMetrics`, and check the configuration of your dashboards and
   `prometheus-adapter`.
1. Ensure the Prometheus PersistentVolumeClaim (PVC) is retained.

   > [!warning]
   > If the PVC does not have the `keep` annotation when you set `prometheus.install: false`,
   > Helm deletes the PVC and all stored metrics.

   Starting with GitLab chart 10.7 (GitLab 19.7), the PVC has the
   `helm.sh/resource-policy: keep` annotation by default. Check the annotation:

   ```shell
   kubectl get pvc <RELEASE>-prometheus-server -n <NAMESPACE> \
     -o jsonpath='{.metadata.annotations.helm\.sh/resource-policy}'
   ```

   If the command does not return `keep`, add the annotation before you change the release:

   ```shell
   kubectl annotate pvc <RELEASE>-prometheus-server -n <NAMESPACE> helm.sh/resource-policy=keep
   ```

## Compare the bundled Prometheus with its replacements

With the default values, the bundled Prometheus collects only GitLab component metrics and
Kubernetes API server metrics. The other features are disabled, unless you enabled them in your
`prometheus` values. For each feature, the table shows where it comes from after the migration:

| Feature | Bundled Prometheus default | Own Helm release | Prometheus Operator with `kube-prometheus-stack` |
|:--------|:---------------------------|:-----------------|:-----------------------------------------------|
| GitLab component metrics | Collected by the `kubernetes-pods` and `kubernetes-service-endpoints` jobs | GitLab scrape jobs, or the [default scrape jobs](#switch-to-the-default-scrape-jobs) | GitLab `ServiceMonitor` and `PodMonitor` resources |
| Kubernetes API server metrics | Collected by the `kubernetes-apiservers` job | Collected | Collected by `kube-prometheus-stack` |
| kubelet and cAdvisor container metrics | Not collected | Collected only by the [default scrape jobs](#switch-to-the-default-scrape-jobs) | Collected by `kube-prometheus-stack` |
| Node exporter | Disabled | `prometheus-node-exporter.enabled: true` | Included in `kube-prometheus-stack` |
| kube-state-metrics | Disabled | `kube-state-metrics.enabled: true` | Included in `kube-prometheus-stack` |
| Pushgateway | Disabled | `prometheus-pushgateway.enabled: true` | Not included in `kube-prometheus-stack` |
| Alertmanager | Disabled | `alertmanager.enabled: true` | Included in `kube-prometheus-stack` |
| Alerting and recording rules | None included | Your rules in `serverFiles` move with the [exported values](#move-alerting-rules-and-alertmanager) | `PrometheusRule` resources |
| Service probes (`kubernetes-services` job) | Only with a blackbox exporter that you provide | Only with a blackbox exporter that you provide | `Probe` resources with a blackbox exporter that you provide |
| Grafana dashboards | Not included | Not included | Grafana with Kubernetes dashboards, included in `kube-prometheus-stack` |

The GitLab chart does not include Grafana dashboards or alerting rules for GitLab components.

## Impact during the migration

The upgrade that sets `prometheus.install: false` removes the bundled Prometheus, except its PVC,
and does not restart GitLab Pods. Depending on the migration path, other steps can restart GitLab
Pods, interrupt metrics collection, or affect KEDA `prometheus` triggers:

| Migration path | Metrics collection | GitLab Pods | KEDA `prometheus` triggers |
|:---------------|:-------------------|:------------|:---------------------------|
| Own Helm release | Stops from the GitLab upgrade until the new Prometheus Pod is ready. | No restart. | Fail until the new Prometheus Pod is ready. The [KEDA fallback](#configure-a-keda-fallback) applies. |
| Switch to the default scrape jobs | Continues. Prometheus reloads its configuration without a restart. | No restart. | Queries with the old labels return an empty result. KEDA uses `0`, unless you set `ignoreNullValues: "false"`. |
| Prometheus Operator | Starts on the new Prometheus without history. | [Restart](#gitlab-pod-restarts) when you enable `ServiceMonitor` or `PodMonitor` resources. | Return an empty result until the new Prometheus collects the metric. |
| External service | Starts on the new service without history. | [Restart](#gitlab-pod-restarts) if you enable `ServiceMonitor` or `PodMonitor` resources. No restart if the collector uses the Pod annotations. | Return an empty result until the service has the metric. |

### GitLab Pod restarts

When you enable `ServiceMonitor` or `PodMonitor` resources, the GitLab chart changes the Pod
template of the affected components, and Kubernetes restarts their Pods:

- For each component with an enabled `ServiceMonitor` or `PodMonitor`, the chart removes the
  `gitlab.com/prometheus_*` and `prometheus.io/*` scrape annotations from the Pod template.
- For components with metrics that are disabled by default, like Workhorse
  (`workhorse.metrics.enabled`) and the container registry (`registry.metrics.enabled`), the chart
  changes the configuration. For Workhorse, the chart also adds a metrics port.

The Pods restart as follows:

- Deployments, like Webservice, Sidekiq, the container registry, KAS, and GitLab Exporter, restart
  with a rolling update.
- Gitaly Pods restart one at a time. Gitaly runs one replica by default, so Git operations fail
  until the new Gitaly Pod is ready. Plan the upgrade in a maintenance window.

## Migrate the bundled Prometheus

Choose one migration path, and follow only the steps for that path:

| Migration path | Same server address | Same label names | Keeps stored metrics | Description |
|:---------------|:--------------------|:-----------------|:---------------------|:------------|
| [Own Helm release](#to-its-own-helm-release) | {{< yes >}} | {{< yes >}} | {{< yes >}} | Reuses the configuration and the PVC of the bundled Prometheus. KEDA triggers and dashboards work without changes. |
| [Own Helm release](#to-its-own-helm-release), then [default scrape jobs](#switch-to-the-default-scrape-jobs) | {{< yes >}} | {{< no >}} | {{< yes >}} | Removes the GitLab-specific scrape configuration. Queries must use the `namespace` and `pod` labels. |
| [Prometheus Operator](#to-the-prometheus-operator) | {{< no >}} | {{< no >}} | {{< no >}} | GitLab components create `ServiceMonitor` and `PodMonitor` resources. Queries must use the [Prometheus Operator labels](#change-the-label-names). |
| [External Prometheus-compatible service](#to-an-external-prometheus-compatible-service) | {{< no >}} | Depends on the collector | {{< no >}} | Sends metrics to a managed or central service. Queries often require authentication. |

The metrics of the bundled Prometheus stay on its PVC until you
[delete the PVC](#delete-the-bundled-prometheus-data).

### To its own Helm release

Install the Prometheus community chart as a separate Helm release with the same configuration
and the same name as the bundled Prometheus. The new release reuses the existing PVC.

Prerequisites:

- [`yq`](https://github.com/mikefarah/yq) version 4.
- The PVC has the `helm.sh/resource-policy: keep` annotation.

Prometheus does not collect metrics between the GitLab upgrade and the installation of the new
release. To control the replica count while KEDA triggers fail,
[configure a KEDA fallback](#configure-a-keda-fallback) first.

To move Prometheus to its own Helm release:

1. Get the version of the Prometheus chart that your GitLab chart version uses:

   ```shell
   helm show chart gitlab/gitlab --version <CHART_VERSION> \
     | yq '.dependencies[] | select(.name == "prometheus") | .version'
   ```

1. Export the Prometheus defaults of the GitLab chart:

   ```shell
   helm show values gitlab/gitlab --version <CHART_VERSION> \
     | yq '.prometheus | del(.install)' > prometheus-defaults.yaml
   ```

1. Export the Prometheus values that you set for your release:

   ```shell
   helm get values <RELEASE> -n <NAMESPACE> -o yaml \
     | yq '.prometheus // {} | del(.install)' > prometheus-overrides.yaml
   ```

1. Disable the bundled Prometheus in your GitLab values:

   ```yaml
   prometheus:
     install: false
   ```

1. Upgrade the GitLab release:

   ```shell
   helm upgrade <RELEASE> gitlab/gitlab -n <NAMESPACE> -f <YOUR_VALUES_FILE>
   ```

   Helm deletes the bundled Prometheus, but keeps the PVC.

1. Confirm the PVC is still `Bound`:

   ```shell
   kubectl get pvc <RELEASE>-prometheus-server -n <NAMESPACE>
   ```

1. Install the Prometheus chart with the exported values. Use the version from the first step:

   ```shell
   helm install <RELEASE>-prometheus oci://ghcr.io/prometheus-community/charts/prometheus \
     --version <PROMETHEUS_CHART_VERSION> -n <NAMESPACE> \
     -f prometheus-defaults.yaml -f prometheus-overrides.yaml \
     --set server.fullnameOverride=<RELEASE>-prometheus-server \
     --set server.persistentVolume.existingClaim=<RELEASE>-prometheus-server
   ```

   `server.fullnameOverride` keeps the Service name `<RELEASE>-prometheus-server`. Tools that query
   `http://<RELEASE>-prometheus-server.<NAMESPACE>.svc` continue to work.

1. Confirm that Prometheus still has the metrics from before the migration:

   ```shell
   kubectl exec -n <NAMESPACE> deploy/<RELEASE>-prometheus-server -c prometheus-server -- \
     wget -qO- 'http://localhost:9090/api/v1/query?query=min_over_time(timestamp(up{job="prometheus"})[1h:1m])'
   ```

   The returned timestamp is the oldest sample in the last hour. It must be older than the
   time of the GitLab upgrade.

From now on, upgrade the Prometheus release separately from the GitLab release. The PVC does
not belong to any Helm release. Helm does not delete the PVC when you uninstall the Prometheus
release.

#### Switch to the default scrape jobs

The Prometheus release still uses the GitLab scrape jobs, which find Pods by their
`gitlab.com/prometheus_*` annotations. GitLab components also have the standard `prometheus.io/*`
annotations. You can replace the GitLab scrape jobs with the default scrape jobs of the Prometheus
chart, and no longer maintain GitLab-specific configuration.

The default scrape jobs change these labels:

| GitLab scrape job label | Default scrape job label |
|:------------------------|:-------------------------|
| `kubernetes_namespace`  | `namespace` |
| `kubernetes_pod_name`   | `pod` |

The `job` label and the Pod labels, like `app`, do not change. Update the queries in your
dashboards, KEDA triggers, and `prometheus-adapter` configuration. Queries that use the old labels
return an empty result. By default, KEDA treats an empty result as `0` and scales the workload down
without an error. To use the [KEDA fallback](#configure-a-keda-fallback) instead, set
`ignoreNullValues: "false"` on the trigger.

The default scrape jobs also collect metrics from the Kubernetes nodes and cAdvisor.

The bundled Envoy Gateway has only the `gitlab.com/prometheus_*` annotations. This applies to the
Envoy Gateway Pods that the chart installs (`global.gatewayApi.installEnvoy: true`, the default)
and to the Envoy proxy Pods that the chart configures (`global.gatewayApi.configureEnvoy`). It does
not apply to an Envoy Gateway that you install and configure outside the GitLab chart.

To collect the Envoy Gateway metrics with the default scrape jobs, add the `prometheus.io/scrape`,
`prometheus.io/port`, and `prometheus.io/path` annotations to `envoy-gateway.deployment.pod.annotations`
and `gatewayApiResources.envoy.proxySpec.provider.kubernetes.envoyDeployment.pod.annotations`.

To switch to the default scrape jobs:

1. Remove the GitLab scrape jobs from the exported defaults:

   ```shell
   yq -i 'del(.scrapeConfigs) | del(.serverFiles."prometheus.yml".scrape_configs)' prometheus-defaults.yaml
   ```

   Keep the other values. For example, `server.containerSecurityContext.runAsUser: 1000` matches the
   owner of the files on the PVC.

1. Upgrade the Prometheus release:

   ```shell
   helm upgrade <RELEASE>-prometheus oci://ghcr.io/prometheus-community/charts/prometheus \
     --version <PROMETHEUS_CHART_VERSION> -n <NAMESPACE> \
     -f prometheus-defaults.yaml -f prometheus-overrides.yaml \
     --set server.fullnameOverride=<RELEASE>-prometheus-server \
     --set server.persistentVolume.existingClaim=<RELEASE>-prometheus-server
   ```

1. [Update your KEDA and HPA queries](#update-keda-and-hpa-queries) to use the `namespace` and `pod`
   labels.

### To the Prometheus Operator

GitLab components can create `ServiceMonitor` and `PodMonitor` resources for the
[Prometheus Operator](https://prometheus-operator.dev/). The chart creates these resources only if
the `monitoring.coreos.com/v1` API is available or if you set `global.monitoring.enabled: true`.
For more information, see [Configure Monitoring settings](../../charts/globals.md#configure-monitoring-settings).

Prerequisites:

- A monitoring stack that reads `ServiceMonitor` and `PodMonitor` resources, for example
  [`kube-prometheus-stack`](#install-kube-prometheus-stack) or
  [another compatible collector](#use-another-prometheus-operator-compatible-collector).
- The Prometheus Operator custom resource definitions (CRDs). `kube-prometheus-stack` installs them.
  Without the CRDs, the chart does not create the monitoring resources, or the upgrade fails if you
  set `global.monitoring.enabled: true`.
- Your Prometheus selects `ServiceMonitor` and `PodMonitor` resources in the GitLab namespace.

When you enable the `ServiceMonitor` or `PodMonitor` of a component, the Pods of the component
restart without the `gitlab.com/prometheus_*` scrape annotations. The bundled Prometheus then
stops collecting metrics from that component. Update your KEDA and HPA queries in the same
upgrade. For the restart impact, see [GitLab Pod restarts](#gitlab-pod-restarts).

#### Install `kube-prometheus-stack`

[`kube-prometheus-stack`](https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack)
installs the Prometheus Operator, its CRDs, Prometheus, Alertmanager, Grafana, Node exporter, and
kube-state-metrics. If your cluster already runs `kube-prometheus-stack`, skip the installation.

1. Install `kube-prometheus-stack`:

   ```shell
   helm install kube-prometheus-stack oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack \
     --namespace monitoring --create-namespace
   ```

1. Note the label that your Prometheus uses to select monitoring resources:

   ```shell
   kubectl get prometheus -n monitoring -o jsonpath='{.items[0].spec.serviceMonitorSelector}'
   ```

   By default, `kube-prometheus-stack` selects `ServiceMonitor`, `PodMonitor`, and `PrometheusRule`
   resources with the label `release: <KUBE_PROMETHEUS_STACK_RELEASE>`, for example
   `release: kube-prometheus-stack`. Add this label to the GitLab monitoring resources with
   `additionalLabels` when you [migrate the GitLab release](#migrate-the-gitlab-release).

With the release name `kube-prometheus-stack`, Prometheus is available at
`http://kube-prometheus-stack-prometheus.monitoring.svc:9090`. Use this address in KEDA triggers,
the `prometheus-adapter` configuration, and Grafana data sources.

#### Use another Prometheus Operator-compatible collector

Other monitoring stacks can also read the GitLab `ServiceMonitor` and `PodMonitor` resources:

- [OpenShift monitoring for user-defined projects](https://docs.redhat.com/en/documentation/monitoring_stack_for_red_hat_openshift/4.20/html-single/configuring_user_workload_monitoring/index):
  Set `enableUserWorkload: true` in the `cluster-monitoring-config` ConfigMap in the
  `openshift-monitoring` namespace. OpenShift provides the Prometheus Operator and its CRDs, so do
  not install `kube-prometheus-stack` or the CRDs. A `ServiceMonitor` in a user-defined project discovers
  only Services in the same namespace. The GitLab chart creates its monitoring resources in the
  release namespace. OpenShift also supports `PrometheusRule` resources for alerting.
- [Grafana Alloy](https://grafana.com/docs/alloy/latest/reference/components/prometheus/prometheus.operator.servicemonitors/):
  Use the `prometheus.operator.servicemonitors` and `prometheus.operator.podmonitors` components.
  With `crds.create: true`, the Alloy Helm chart installs only its own `PodLogs` CRD, not the
  `ServiceMonitor` and `PodMonitor` CRDs. Install the Prometheus Operator CRDs separately.
- [VictoriaMetrics operator](https://docs.victoriametrics.com/operator/integrations/prometheus/):
  By default, the operator converts `ServiceMonitor`, `PodMonitor`, and `PrometheusRule` resources
  to VictoriaMetrics resources. The operator does not install the Prometheus Operator CRDs.

To install only the Prometheus Operator CRDs, use the
[`prometheus-operator-crds` chart](https://github.com/prometheus-community/helm-charts/tree/main/charts/prometheus-operator-crds):

```shell
helm install prometheus-operator-crds oci://ghcr.io/prometheus-community/charts/prometheus-operator-crds
```

> [!warning]
> When you uninstall the `prometheus-operator-crds` release, Helm deletes the CRDs and all
> `ServiceMonitor`, `PodMonitor`, and `PrometheusRule` resources in the cluster.

#### Migrate the GitLab release

To migrate the GitLab release to the Prometheus Operator:

1. Enable the monitoring resources in your GitLab values:

   ```yaml
   gitlab:
     webservice:
       metrics:
         serviceMonitor:
           enabled: true
       workhorse:
         metrics:
           enabled: true
           serviceMonitor:
             enabled: true
     sidekiq:
       metrics:
         podMonitor:
           enabled: true
     gitaly:
       metrics:
         serviceMonitor:
           enabled: true
     gitlab-exporter:
       metrics:
         serviceMonitor:
           enabled: true
     kas:
       metrics:
         serviceMonitor:
           enabled: true
   registry:
     metrics:
       enabled: true
       serviceMonitor:
         enabled: true
   ```

   If your Prometheus selects monitoring resources by label, add the label to each resource with
   `metrics.serviceMonitor.additionalLabels` or `metrics.podMonitor.additionalLabels`.
   For example, for `kube-prometheus-stack`:

   ```yaml
   gitlab:
     webservice:
       metrics:
         serviceMonitor:
           enabled: true
           additionalLabels:
             release: kube-prometheus-stack
       workhorse:
         metrics:
           enabled: true
           serviceMonitor:
             enabled: true
             additionalLabels:
               release: kube-prometheus-stack
     sidekiq:
       metrics:
         podMonitor:
           enabled: true
           additionalLabels:
             release: kube-prometheus-stack
   ```

   Add the label to the `gitaly`, `gitlab-exporter`, `kas`, and `registry` resources the same way.
   If you use Praefect, GitLab Shell, or GitLab Pages, enable their resources the same way.
   GitLab Shell metrics require `gitlab.gitlab-shell.sshDaemon: gitlab-sshd`.

1. In the same values, [update your KEDA queries](#update-keda-and-hpa-queries) to use the new
   server and label names.
1. Upgrade the GitLab release:

   ```shell
   helm upgrade <RELEASE> gitlab/gitlab -n <NAMESPACE> -f <YOUR_VALUES_FILE>
   ```

1. Update the `prometheus-adapter` configuration, if you use `hpa.customMetrics`.
1. Confirm that your Prometheus collects metrics from the GitLab components.
1. Disable the bundled Prometheus in your GitLab values:

   ```yaml
   prometheus:
     install: false
   ```

1. Upgrade the GitLab release:

   ```shell
   helm upgrade <RELEASE> gitlab/gitlab -n <NAMESPACE> -f <YOUR_VALUES_FILE>
   ```

1. When you no longer need the old metrics, [delete the PVC](#delete-the-bundled-prometheus-data).

### To an external Prometheus-compatible service

To send GitLab metrics to a managed or central service, for example Amazon Managed Service for
Prometheus, Google Cloud Managed Service for Prometheus, Grafana Mimir, or Thanos:

1. Collect the GitLab metrics with a tool that your service supports. If the tool supports
   `ServiceMonitor` and `PodMonitor` resources, enable them as described in
   [migrate the GitLab release](#migrate-the-gitlab-release). Otherwise, configure the tool to
   discover Pods with the `gitlab.com/prometheus_scrape: "true"` annotation.
1. [Update your KEDA and HPA queries](#update-keda-and-hpa-queries) to use the service address. Most
   services require authentication. If you enabled `ServiceMonitor` or `PodMonitor` resources,
   update the KEDA queries in the same upgrade.
1. Disable the bundled Prometheus in your GitLab values and upgrade the GitLab release:

   ```yaml
   prometheus:
     install: false
   ```

1. When you no longer need the old metrics, [delete the PVC](#delete-the-bundled-prometheus-data).

## Update KEDA and HPA queries

The chart creates KEDA `ScaledObjects` with `cpu` and `memory` triggers from the `hpa.cpu` and
`hpa.memory` settings. These triggers do not use Prometheus, and you do not need to change them.

Update the queries that you added yourself:

- `keda.triggers` entries with `type: prometheus`.
- The `prometheus-adapter` configuration that serves `hpa.customMetrics`.

If a `prometheus` trigger cannot reach its server, KEDA cannot calculate the metric. The
Horizontal Pod Autoscaler then does not scale down the workload.

### Change the label names

The bundled Prometheus adds labels from its own scrape configuration. The Prometheus Operator
adds different labels. If you migrate to the Prometheus Operator or to an external service,
update the label names in your queries:

| Bundled Prometheus label | Prometheus Operator label |
|:-------------------------|:--------------------------|
| `kubernetes_namespace`   | `namespace` |
| `kubernetes_pod_name`    | `pod` |
| `kubernetes_name`        | `service` |
| `app`, `release`, and other Pod labels | Not added by default. |
| `job="kubernetes-pods"`, `job="kubernetes-service-endpoints"` | `job="<SERVICE_NAME>"` for a `ServiceMonitor`, for example `job="gitlab-webservice-default"`. `job="<NAMESPACE>/<PODMONITOR_NAME>"` for a `PodMonitor`, for example `job="gitlab/gitlab-sidekiq"`. |

For example, change `sum(sidekiq_queue_size{kubernetes_namespace="gitlab",name="default"})` to
`sum(sidekiq_queue_size{namespace="gitlab",name="default"})`.

A new Prometheus has no history. Until the new Prometheus has collected data for the time range
of a query, for example `[5m]` in a `rate()` query, the query returns incomplete results.

### Configure a KEDA fallback

Set `keda.fallback` to use a fixed replica count when a trigger fails. KEDA supports fallback
only for triggers with `metricType: AverageValue`, and not for `cpu` and `memory` triggers.

A query that returns an empty result does not fail by default. KEDA uses `0` instead. An empty
result happens when the new Prometheus has no data yet, or when a query uses the wrong labels.
To use the fallback for an empty result, set `ignoreNullValues: "false"`.

To authenticate to an external service, create a KEDA `TriggerAuthentication` resource outside the
GitLab chart, and reference it in the trigger with `authenticationRef`. For more information, see
the [KEDA Prometheus scaler documentation](https://keda.sh/docs/latest/scalers/prometheus/).

```yaml
gitlab:
  sidekiq:
    keda:
      enabled: true
      fallback:
        failureThreshold: 3
        replicas: 4
      triggers:
        - type: prometheus
          metricType: AverageValue
          metadata:
            serverAddress: <PROMETHEUS_URL>
            query: sum(sidekiq_queue_size{namespace="<NAMESPACE>",name="default"})
            threshold: "100"
            ignoreNullValues: "false"
          authenticationRef:
            name: <TRIGGER_AUTHENTICATION_NAME>
```

### Configure HPA custom metrics

`hpa.customMetrics` replaces the metrics of the Horizontal Pod Autoscaler of a component. The chart
creates the Horizontal Pod Autoscaler only if KEDA is disabled for the component. A metrics
adapter, like [`prometheus-adapter`](https://github.com/prometheus-community/helm-charts/tree/main/charts/prometheus-adapter),
serves the metrics from Prometheus.

After the migration, point `prometheus-adapter` to the new Prometheus, and update the label names in
its rules. For example, to serve the Sidekiq queue size per namespace from `kube-prometheus-stack`:

```yaml
prometheus:
  url: http://kube-prometheus-stack-prometheus.monitoring.svc
  port: 9090
rules:
  default: false
  custom:
    - seriesQuery: 'sidekiq_queue_size{namespace!=""}'
      resources:
        overrides:
          namespace:
            resource: namespace
      name:
        as: sidekiq_queue_size
      metricsQuery: sum(<<.Series>>{<<.LabelMatchers>>}) by (<<.GroupBy>>)
```

Then reference the metric in your GitLab values:

```yaml
gitlab:
  sidekiq:
    hpa:
      customMetrics:
        - type: Object
          object:
            describedObject:
              apiVersion: v1
              kind: Namespace
              name: <NAMESPACE>
            metric:
              name: sidekiq_queue_size
            target:
              type: Value
              value: "100"
```

> [!note]
> KEDA registers the Kubernetes external metrics API. If KEDA runs in your cluster,
> `prometheus-adapter` cannot serve `External` metrics. Use `Object` or `Pods` metrics from the custom
> metrics API instead, as in the example.

## Update dashboards and alerts

Dashboards and alerting rules that query the bundled Prometheus need the new Prometheus address,
the new label names, or both.

### Update Grafana dashboards

To update Grafana dashboards:

1. Point the Prometheus data source to the new Prometheus:
   - If you [moved Prometheus to its own Helm release](#to-its-own-helm-release),
     the address does not change.
   - The Grafana of `kube-prometheus-stack` has a data source for its Prometheus. For example,
     `http://kube-prometheus-stack-prometheus.monitoring:9090/`.
   - For another Grafana, set the data source URL to the address of the new Prometheus.
1. In the dashboard queries, [change the label names](#change-the-label-names).

### Move alerting rules and Alertmanager

The bundled Prometheus has no alerting rules, and its Alertmanager is disabled by default. If you
added rules to `prometheus.serverFiles`, like `alerting_rules.yml` and `recording_rules.yml`, or
enabled `prometheus.alertmanager`, move them:

- If you [moved Prometheus to its own Helm release](#to-its-own-helm-release), your
  rules and Alertmanager settings are part of `prometheus-overrides.yaml`. Check the file before you
  install the new release.
- If you migrate to the Prometheus Operator, create a `PrometheusRule` resource for your rule groups.
  The `groups` use the same format as the rule files. Add the label that your Prometheus selects, and
  [change the label names](#change-the-label-names) in the expressions:

  ```yaml
  apiVersion: monitoring.coreos.com/v1
  kind: PrometheusRule
  metadata:
    name: gitlab-sidekiq
    namespace: <NAMESPACE>
    labels:
      release: kube-prometheus-stack
  spec:
    groups:
      - name: gitlab-sidekiq
        rules:
          - alert: GitLabSidekiqQueueBacklog
            expr: sum(sidekiq_queue_size{namespace="<NAMESPACE>"}) > 100
            for: 15m
            labels:
              severity: warning
            annotations:
              summary: Sidekiq queues hold more than 100 jobs.
  ```

  Configure the receivers and routes of the `kube-prometheus-stack` Alertmanager with its
  `alertmanager.config` value.

## Delete the bundled Prometheus data

The PVC of the bundled Prometheus stays in the cluster until you delete it. When you no longer
need the old metrics, delete the PVC:

```shell
kubectl delete pvc <RELEASE>-prometheus-server -n <NAMESPACE>
```

Do not delete the PVC if you [moved Prometheus to its own Helm release](#to-its-own-helm-release).
The new release uses the PVC.
