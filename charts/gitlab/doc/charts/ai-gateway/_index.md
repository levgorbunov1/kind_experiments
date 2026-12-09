---
stage: AI Platform
group: AI Model Services
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
description: Deploy a self-hosted AI Gateway as a subchart alongside your GitLab instance.
title: AI Gateway chart
---

{{< details >}}

- Tier: Premium, Ultimate
- Offering: GitLab Self-Managed
- Status: Experiment

{{< /details >}}

The AI Gateway chart deploys a [self-hosted AI Gateway](https://docs.gitlab.com/install/install_ai_gateway/) as a subchart alongside your GitLab instance.
It enables GitLab Duo Self-Hosted and the GitLab Duo Agent Platform on Kubernetes.
This feature is an [experiment](https://docs.gitlab.com/policy/development_stages_support/).

Prerequisites:

- TLS is required for the GitLab URL. In production mode, the AI gateway requires the GitLab endpoint to be secured to perform authentication with the GitLab instance.
  Because this configuration is set correctly by default, no action is required.
- Either:
  - A cloud license applied with [usage billing](https://docs.gitlab.com/subscriptions/gitlab_credits/) enabled.
  - An offline license with the
    [GitLab Duo Agent Platform Self-Hosted](https://docs.gitlab.com/subscriptions/subscription-add-ons/#gitlab-duo-agent-platform-self-hosted) addon.

## Configure and deploy the chart

To configure and deploy the chart:

1. Deploy the chart with the following configuration:

   ```yaml
   global:
     hosts:
       domain: <YOUR_DOMAIN>

   ai-gateway:
     install: true
     # Remove the deprecated combined Service. New installs do not need it.
     legacyService:
       enabled: false
   ```

1. Confirm that the chart created the Services for the AI gateway API and the GitLab Duo Agent Platform service:

   ```shell
   kubectl get svc -n <NAMESPACE> <RELEASE_NAME>-ai-gateway-api <RELEASE_NAME>-ai-gateway-duo-workflow
   ```

1. After the chart is deployed and your instance is available, on in the upper-right corner of your GitLab instance, select {{< ui text="Admin" >}}.
1. In the left sidebar, select {{< ui text="GitLab Duo" >}}.
1. Select {{< ui text="Change configuration" >}} and:
   - Change the {{< ui text="Local AI Gateway URL" >}} to `http://<RELEASE_NAME>-ai-gateway-api.<NAMESPACE>.svc`.
   - Change the {{< ui text="Local URL for the GitLab Duo Agent Platform service" >}}
     to `<RELEASE_NAME>-ai-gateway-duo-workflow.<NAMESPACE>.svc:50052`.
   - Clear the checkbox {{< ui text="Use TLS for the GitLab Duo Agent Platform service" >}}.
   - If you are using an offline license, make sure you select a model for the {{< ui text="Code Suggestions" >}} and the {{< ui text="GitLab Duo Agent Platform" >}} features.
   For more information, see [configure GitLab to use self-hosted models](https://docs.gitlab.com/administration/gitlab_duo_self_hosted/configure_duo_features/).
1. Select {{< ui text="Save changes" >}}.
1. On the {{< ui text="GitLab Duo" >}} page (`/admin/gitlab_duo`), select {{< ui text="Run health check" >}} to verify that everything is working correctly.

## Move to the separate AI gateway Services

{{< history >}}

- [Introduced](https://gitlab.com/gitlab-org/charts/gitlab/-/merge_requests/5668) in GitLab 19.7.

{{< /history >}}

The AI gateway chart runs the AI gateway API and the GitLab Duo Agent Platform service in separate Deployments.
Each Deployment has its own Service:

| Service                                  | Port                | Description                                                      |
|------------------------------------------|---------------------|------------------------------------------------------------------|
| `<RELEASE_NAME>-ai-gateway-api`          | 80, or 443 with TLS | AI gateway API.                                                  |
| `<RELEASE_NAME>-ai-gateway-duo-workflow` | 50052               | GitLab Duo Agent Platform service (gRPC).                        |
| `<RELEASE_NAME>-ai-gateway`              | Both                | Deprecated combined Service. Removed in AI gateway chart 0.17.0. |

While `ai-gateway.legacyService.enabled` is `true`, the default, the chart keeps the
`<RELEASE_NAME>-ai-gateway` Service, and the chart Gateway API routes send traffic to it.
The API pod also keeps running the GitLab Duo Agent Platform service behind that Service.

If your GitLab Duo configuration uses `<RELEASE_NAME>-ai-gateway`, move it to the new Services
before you upgrade to a GitLab chart version that includes AI gateway chart 0.17.0.

To move to the new Services:

1. If you [configured internal TLS](#configure-internal-tls), reissue the certificate to also cover
   `<RELEASE_NAME>-ai-gateway-api` and `<RELEASE_NAME>-ai-gateway-duo-workflow`,
   and their `.<NAMESPACE>.svc` forms.
1. In the upper-right corner of your GitLab instance, select {{< ui text="Admin" >}}.
1. In the left sidebar, select {{< ui text="GitLab Duo" >}}.
1. Select {{< ui text="Change configuration" >}} and:
   - In the {{< ui text="Local AI Gateway URL" >}}, change `<RELEASE_NAME>-ai-gateway` to `<RELEASE_NAME>-ai-gateway-api`.
   - In the {{< ui text="Local URL for the GitLab Duo Agent Platform service" >}},
     change `<RELEASE_NAME>-ai-gateway` to `<RELEASE_NAME>-ai-gateway-duo-workflow`.
1. Select {{< ui text="Save changes" >}}.
1. Remove the deprecated Service:

   ```yaml
   ai-gateway:
     legacyService:
       enabled: false
   ```

1. Deploy the changes.
1. On the {{< ui text="GitLab Duo" >}} page (`/admin/gitlab_duo`), select {{< ui text="Run health check" >}}.

If you [configured external access](#configure-external-access-for-gitlab-duo-workflow-runners),
the external URLs do not change. Reissue the certificate if you use internal TLS, then set `legacyService.enabled: false`.

## Configure the GitLab URL

The AI gateway calls your GitLab instance to authenticate requests.
By default, the chart uses the GitLab URL derived from `global.hosts`.

If the AI gateway must reach GitLab through a different URL, set it in `ai-gateway.gitlab.url`.
The API URL defaults to `<url>/api/v4`. To use a different API URL, set `ai-gateway.gitlab.apiUrl`.

```yaml
ai-gateway:
  install: true
  gitlab:
    url: https://gitlab.example.com
    # Optional, defaults to the URL above with /api/v4 appended
    apiUrl: https://gitlab.example.com/api/v4
```

The URL must use HTTPS, because the AI gateway requires a secured GitLab endpoint in production mode.

## Use your own JWT signing keys

The AI gateway signs and validates its own short-lived tokens with four RSA keys.
By default, the [shared-secrets job](../shared-secrets.md) generates them into these secrets:

| Value                      | Default secret                                        | Default key                |
|----------------------------|-------------------------------------------------------|----------------------------|
| `aigwSigningKey`           | `<release>-ai-gateway-aigw-signing-secret`            | `aigwSigningKey`           |
| `aigwValidationKey`        | `<release>-ai-gateway-aigw-validation-secret`         | `aigwValidationKey`        |
| `duoWorkflowSigningKey`    | `<release>-ai-gateway-duo-workflow-signing-secret`    | `duoWorkflowSigningKey`    |
| `duoWorkflowValidationKey` | `<release>-ai-gateway-duo-workflow-validation-secret` | `duoWorkflowValidationKey` |

To use keys you manage yourself, create the secrets before you deploy the chart,
then reference them:

```yaml
ai-gateway:
  install: true
  aigwSigningKey:
    secret: my-aigw-signing-secret
    key: aigw_signing.key
  aigwValidationKey:
    secret: my-aigw-validation-secret
    key: aigw_validation.key
  duoWorkflowSigningKey:
    secret: my-duo-workflow-signing-secret
    key: duo_workflow_signing.key
  duoWorkflowValidationKey:
    secret: my-duo-workflow-validation-secret
    key: duo_workflow_validation.key
```

If you set only `secret`, `key` keeps its default.
The shared-secrets job does not change a secret that already exists.
If a referenced secret does not exist, the job generates a key into it.

For the commands to generate the keys, see [AI Gateway secret](../../installation/secrets.md#ai-gateway-secret).

## Configure internal TLS

{{< history >}}

- [Introduced](https://gitlab.com/gitlab-org/distribution/team-tasks/-/work_items/1842) in GitLab 19.1.

{{< /history >}}

Prerequisites:

- The `self-hosted-v19.1.X-ee` or later tag for the
  AI-Gateway [container image](https://gitlab.com/gitlab-org/modelops/applied-ml/code-suggestions/ai-assist/container_registry/3809284?orderBy=PUBLISHED_AT&search%5B%5D=self-hosted).
- A certificate for the service hostnames `<RELEASE_NAME>-ai-gateway-api` and `<RELEASE_NAME>-ai-gateway-duo-workflow`,
  and their `.<NAMESPACE>.svc` forms.
  While `ai-gateway.legacyService.enabled` is `true`, the certificate must also cover `<RELEASE_NAME>-ai-gateway`
  and `<RELEASE_NAME>-ai-gateway.<NAMESPACE>.svc`.

To configure TLS:

1. Add the issuing certificate to the secrets of your cluster with the following command:

   ```shell
   kubectl create secret tls aigw-tls --cert=<PATH-TO-CERT-FILE> --key=<PATH-TO-KEY-FILE> -n gitlab
   ```

1. Add the issuing certificate in the [Custom Certificate Authorities](../globals.md#custom-certificate-authorities).
1. Deploy the chart with the following configuration:

   ```yaml
   global:
     hosts:
       domain: <YOUR_DOMAIN>
     # Custom authority configured before
     certificates:
       customCAs:
         - secret: secret-custom-ca

   ai-gateway:
     image:
       # A 19.1 or later tag is required
       tag: self-hosted-v19.1.0-ee
     install: true
     # Make sure the probes access the service under the right scheme
     livenessProbe:
       httpGet:
         scheme: HTTPS
     readinessProbe:
       httpGet:
         scheme: HTTPS
     # The name of the secret where the certificate and its keys are stored
     tls:
       secretName: aigw-tls
       caSecretName: secret-custom-ca # Same CA as above
   ```

Go to your GitLab Duo configuration page and change the following:

- Change the {{< ui text="Local AI Gateway URL" >}} to `https://<RELEASE_NAME>-ai-gateway-api.<NAMESPACE>.svc`.
- Change the {{< ui text="Local URL for the GitLab Duo Agent Platform service" >}}
  to `<RELEASE_NAME>-ai-gateway-duo-workflow.<NAMESPACE>.svc:50052`.
- Enable the {{< ui text="Use TLS for the GitLab Duo Agent Platform service" >}}.
- If you are using an offline license, make sure you select a model for the {{< ui text="Code Suggestions" >}} and the {{< ui text="GitLab Duo Agent Platform" >}} features. For more information, see [configure GitLab to use self-hosted models](https://docs.gitlab.com/administration/gitlab_duo_self_hosted/configure_duo_features/).

### TLS ciphers suites

{{< history >}}

- [Introduced](https://gitlab.com/gitlab-org/charts/gitlab/-/work_items/6542#note_3533842875) in GitLab 19.2.

{{< /history >}}

Prerequisites:

- The `self-hosted-v19.2.X-ee` or later tag for the
  AI-Gateway [container image](https://gitlab.com/gitlab-org/modelops/applied-ml/code-suggestions/ai-assist/container_registry/3809284?orderBy=PUBLISHED_AT&search%5B%5D=self-hosted).

Currently the TLS cipher suite defaults to TLSv1.2. But it can be changed to any [OpenSSL cipher string](https://docs.openssl.org/3.0/man1/openssl-ciphers/)
by setting the `ai-gateway.tls.ssl_ciphers` like in the following example:

   ```yaml
  ai-gateway:
    image:
      tag: self-hosted-v19.2.0-ee
    install: true
    livenessProbe:
      httpGet:
        scheme: HTTPS
    readinessProbe:
      httpGet:
        scheme: HTTPS
    tls:
      secretName: aigw-tls
      caSecretName: secret-custom-ca
      # Here is where you configure your cipher string
      ssl_ciphers: ECDHE+AESGCM:DHE+AESGCM:ECDHE+CHACHA20:DHE+CHACHA20
   ```

Keep in mind that cipher suites below TLSv1.2 are not supported and will cause issues.

## Configure external access for GitLab Duo Workflow runners

{{< history >}}

- [Introduced](https://gitlab.com/gitlab-org/charts/gitlab/-/work_items/6542) in GitLab 19.2.

{{< /history >}}

Prerequisites:

- The `self-hosted-v19.2.X-ee` or later tag for the
  AI-Gateway [container image](https://gitlab.com/gitlab-org/modelops/applied-ml/code-suggestions/ai-assist/container_registry/3809284?orderBy=PUBLISHED_AT&search%5B%5D=self-hosted).

GitLab Duo Workflow runners connect to the AI Gateway over gRPC from outside the cluster.
To expose the AI Gateway externally, set the parameter `global.gatewayApi.enabled` to `true`.

```yaml
global:
  gatewayApi:
    enabled: true

ai-gateway:
  image:
    tag: self-hosted-v19.2.0-ee
```

Deploy the changes, then go to your GitLab Duo configuration page and change the following:

- Change the {{< ui text="Local AI Gateway URL" >}} to `https://ai-gateway.<YOUR_DOMAIN>`.
- Change the {{< ui text="Local URL for the GitLab Duo Agent Platform service" >}} to `grpc-ai-gateway.<YOUR_DOMAIN>:443`.
- Enable the {{< ui text="Use TLS for the GitLab Duo Agent Platform service" >}}.
- If you are using an offline license, make sure you select a model for the {{< ui text="Code Suggestions" >}} and the {{< ui text="GitLab Duo Agent Platform" >}} features. For more information, see [configure GitLab to use self-hosted models](https://docs.gitlab.com/administration/gitlab_duo_self_hosted/configure_duo_features/).

### End to end encryption

To benefit from end to end encryption from the client all the way to the pod, make sure to enable [internal TLS](#configure-internal-tls).
This is the recommended configuration.

```yaml
global:
  gatewayApi:
    enabled: true

ai-gateway:
  install: true
  image:
    tag: self-hosted-v19.2.0-ee
  livenessProbe:
    httpGet:
      scheme: HTTPS
  readinessProbe:
    httpGet:
      scheme: HTTPS
tls:
  secretName: aigw-tls
  caSecretName: secret-custom-ca
```
