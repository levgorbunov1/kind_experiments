---
stage: Developer Experience
group: Application Lifecycle
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
title: Using the Shared-Secrets Job
---

{{< details >}}

- Tier: Free, Premium, Ultimate
- Offering: GitLab Self-Managed

{{< /details >}}

The `shared-secrets` job is responsible for provisioning a variety of secrets
used across the installation, unless otherwise manually specified. This includes:

1. Initial root password
1. Self-signed TLS certificates for all public services: GitLab, Registry, KAS, and GitLab Pages
1. Registry authentication certificates
1. Registry, GitLab Shell, and Gitaly secrets
1. SSH host keys
1. GitLab Rails secret for [encrypted credentials](https://docs.gitlab.com/administration/encrypted_configuration/)

## Installation command line options

The table below contains all the possible configurations that can be supplied to
the `helm install` command using the `--set` flag:

| Parameter                    | Default                                                    | Description |
|------------------------------|------------------------------------------------------------|-------------|
| `enabled`                    | `true`                                                     | [See Below](#disable-functionality) |
| `env`                        | `production`                                               | Rails environment |
| `provider`                   | `job`                                                      | [See Below](#select-a-provisioning-backend) |
| `podLabels`                  |                                                            | Supplemental Pod labels. Will not be used for selectors. |
| `annotations`                |                                                            | Supplemental Pod annotations. |
| `image.pullPolicy`           | `Always`                                                   | **DEPRECATED**: Use `global.kubectl.image.pullPolicy` instead. |
| `image.pullSecrets`          |                                                            | **DEPRECATED**: Use `global.kubectl.image.pullSecrets` instead. |
| `image.repository`           | `registry.gitlab.com/gitlab-org/build/cng/kubectl`         | **DEPRECATED**: Use `global.kubectl.image.repository` instead. |
| `image.tag`                  | `1f8690f03f7aeef27e727396927ab3cc96ac89e7`                 | **DEPRECATED**: Use `global.kubectl.image.tag` instead. |
| `priorityClassName`          |                                                            | [Priority class](https://kubernetes.io/docs/concepts/scheduling-eviction/pod-priority-preemption/) assigned to pods |
| `rbac.create`                | `true`                                                     | Create RBAC roles and bindings |
| `resources`                  |                                                            | resource requests, limits |
| `securityContext.fsGroup`    | `65534`                                                    | User ID to mount filesystems as |
| `securityContext.runAsUser`  | `65534`                                                    | User ID to run the container as |
| `selfsign.caSubject`         | `GitLab Helm Chart`                                        | selfsign CA Subject |
| `selfsign.image.repository`  | `registry.gitlab.com/gitlab-org/build/cnf/cfssl-self-sign` | selfsign image repository |
| `selfsign.image.pullSecrets` |                                                            | Secrets for the image repository |
| `selfsign.image.tag`         |                                                            | selfsign image tag |
| `selfsign.keyAlgorithm`      | `rsa`                                                      | selfsign cert key algorithm |
| `selfsign.keySize`           | `4096`                                                     | selfsign cert key size |
| `serviceAccount.enabled`     | `true`                                                     | Define serviceAccountName on job(s) |
| `serviceAccount.create`      | `true`                                                     | Create ServiceAccount |
| `serviceAccount.name`        | `RELEASE_NAME-shared-secrets`                              | Service account name to specify on job(s) (and on the serviceAccount itself if `serviceAccount.create=true`) |
| `tolerations`                | `[]`                                                       | Toleration labels for pod assignment |

## Job configuration examples

### `tolerations`

`tolerations` allow you schedule pods on tainted worker nodes

Below is an example use of `tolerations`:

```yaml
tolerations:
- key: "node_label"
  operator: "Equal"
  value: "true"
  effect: "NoSchedule"
- key: "node_label"
  operator: "Equal"
  value: "true"
  effect: "NoExecute"
```

## Select a provisioning backend

`provider` selects what provisions the secrets. Keep the default value, `job`. A
`pre-install` and `pre-upgrade` hook job then generates the secrets.

> [!warning]
> `job` is the only supported value. Other values are reserved for internal use, are not
> supported, and are not intended to be set. Do not change `provider` unless you know what
> you are doing.

Setting a `secret` value such as `global.gitaly.authToken.secret` changes which Secret the
chart uses. The job still generates that Secret, as described in
[How the job treats existing secrets](#how-the-job-treats-existing-secrets).

> [!note]
> Generated secrets are not owned by the Helm release, so `helm uninstall` does not remove
> them. For more information, see [uninstall](../installation/uninstall.md).

## How the job treats existing secrets

The job runs on every install and upgrade. It never rotates a value.

- If a Secret does not exist, the job creates it with every key.
- If a Secret exists, the job keeps every value in it. It adds a missing key only if the
  job passes that key to `kubectl` as a literal. Every token and password is a literal.
- The job never adds a missing key to a Secret it builds from files. If one of these
  Secrets exists, the job leaves it unchanged, even if a key is missing:
  - The registry authentication certificate, `registry-auth.crt` and `registry-auth.key`.
  - The GitLab Shell SSH host keys.
  - The AI Gateway signing and validation keys.
  - The OpenBao static unseal key.
- If every Secret and key exists, the job changes no value. It still applies its labels to
  every Secret, and it writes the Rails `secrets.yml` back with the same content.

The Rails secret is the exception. The job reads its `secrets.yml` and keeps every field
the chart generates that has a value. It generates each of those fields that is missing,
`null`, or empty. Then it writes the whole document back. The new document holds only the
fields the chart generates, under the environment set in `env`. The job drops every other
field, and the blocks of every other environment. It keeps a list as it is, so a rotated
`active_record_encryption_primary_key` survives.

### Repair a Rails secret the job cannot read

If the job cannot read the `secrets.yml` in the Rails secret, it stops and leaves the
Secret unchanged. The install or upgrade fails, and the job log shows one of these errors:

- The file is not valid YAML:

  ```plaintext
  ERROR: <rails-secret-name> holds a secrets.yml that is not valid YAML; leaving it unchanged.
  ```

- The file holds more than one YAML document, for example after a trailing `---`:

  ```plaintext
  ERROR: <rails-secret-name> holds a secrets.yml with more than one YAML document; leaving it unchanged.
  ```

- An environment, or the whole file, is a list instead of a set of keys:

  ```plaintext
  Error: cannot index array with '<key>'
  ```

For example, an older version of the job writes a `db_key_base` list on one line, as
`db_key_base: - <key>`. That line is not valid YAML.

To repair the Secret:

1. Find the name of the Rails secret:

   ```shell
   kubectl get secrets | grep rails-secret
   ```

1. Back up the whole Secret, and save a copy of its `secrets.yml` to edit:

   ```shell
   kubectl get secret <rails-secret-name> -o yaml > rails-secret-backup.yaml
   kubectl get secret <rails-secret-name> -o jsonpath="{.data['secrets\.yml']}" | base64 --decode > gitlab-secrets.yaml
   ```

   Keep `rails-secret-backup.yaml` until GitLab runs with the repaired Secret.

1. Edit `gitlab-secrets.yaml` so that it is one valid YAML document, with the keys of each
   environment under its name. Do not change any key. For example, move each entry of a
   list to its own line:

   ```yaml
   production:
     db_key_base:
       - <key>
   ```

1. Write the edited file to the `secrets.yml` key of the Secret. This command changes only
   that key. It keeps the other keys, labels, annotations, and owner references of the Secret.

   ```shell
   kubectl patch secret <rails-secret-name> --type merge \
     -p "{\"data\":{\"secrets.yml\":\"$(base64 < gitlab-secrets.yaml | tr -d '\n')\"}}"
   ```

1. Run the install or upgrade again.

## Disable functionality

Some users may wish to explicitly disable the functionality provided by this job.
To do this, we have provided the `enabled` flag as a boolean, defaulting to `true`.

To disable the job, pass `--set shared-secrets.enabled=false`, or pass the following
in a YAML via the `-f` flag to `helm`:

```yaml
shared-secrets:
  enabled: false
```

> [!note]
> If you disable this job, you must manually create all secrets,
> and provide all necessary secret content. See [installation/secrets](../installation/secrets.md#manual-secret-creation-optional)
> for further details.

`enabled: false` disables provisioning entirely.

To add a new generated secret to the chart, see
[Add a generated secret](../development/secrets.md).
