require 'spec_helper'
require 'helm_template_helper'
require 'runtime_template_helper'
require 'tomlrb'
require 'yaml'
require 'hash_deep_merge'

describe 'Praefect configuration' do
  def render_toml(raw_template)
    files = raw_template.scan(%r{file\.Read "(/etc/gitlab-secrets/praefect/[^"]+)"}).flatten.uniq.to_h do |path|
      [path, RuntimeTemplate::JUNK_TOKEN]
    end

    Tomlrb.parse(RuntimeTemplate.gomplate(raw_template: raw_template.dup, files: files))
  end

  let(:default_values) do
    HelmTemplate.defaults
  end

  let(:praefect_resources) do
    [
      'Service/test-praefect',
      'ConfigMap/test-praefect',
      'PodDisruptionBudget/test-praefect',
      'StatefulSet/test-praefect'
    ]
  end

  let(:internal_gitaly_resources) do
    [
      'ConfigMap/test-gitaly',
      'PodDisruptionBudget/test-gitaly',
      'Service/test-gitaly',
      'StatefulSet/test-gitaly'
    ]
  end

  let(:gitaly_resources_with_praefect) do
    [
      'ConfigMap/test-gitaly-praefect',
      'PodDisruptionBudget/test-gitaly-default',
      'Service/test-gitaly-default',
      'StatefulSet/test-gitaly-default'
    ]
  end

  context 'with Praefect disabled' do
    let(:values_praefect_disabled) do
      default_values.deep_merge(YAML.safe_load(%(
        global:
          praefect:
            enabled: false
      )))
    end

    let(:template) { HelmTemplate.new(values_praefect_disabled) }

    it 'templates successfully' do
      expect(template.exit_code).to eq(0)
    end

    it 'does not render Praefect resources' do
      praefect_resources.each do |r|
        expect(template.dig(r)).to be_falsey
      end
    end
  end

  context 'with Praefect enabled' do
    let(:values_praefect_enabled) do
      default_values.deep_merge(YAML.safe_load(%(
        global:
          praefect:
            enabled: true
      )))
    end

    let(:template) { HelmTemplate.new(values_praefect_enabled) }

    it 'templates successfully' do
      expect(template.exit_code).to eq(0)
    end

    it 'renders Praefect resources' do
      praefect_resources.each do |r|
        expect(template.dig(r)).to be_truthy
      end
    end

    it 'renders Gitaly resources' do
      gitaly_resources_with_praefect.each do |r|
        expect(template.dig(r)).to be_truthy
      end
    end

    it 'does not render internal Gitaly resources' do
      internal_gitaly_resources.each do |r|
        expect(template.dig(r)).to be_falsey
      end
    end

    it 'enables prometheus_exclude_database_from_default_metrics by default' do
      expect(template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl')).to include('prometheus_exclude_database_from_default_metrics = true')
    end

    it 'logs in JSON format by default' do
      expect(template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl')).to include('format = "json"')
    end

    context 'with a custom logging format' do
      let(:template) do
        HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            praefect:
              logging:
                format: text
        ))))
      end

      it 'renders the configured format' do
        logging_config = template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl')

        expect(logging_config).to include('format = "text"')
        expect(logging_config).not_to include('format = "json"')
      end
    end

    it 'does not render a Sentry table by default' do
      expect(render_toml(template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl'))).not_to have_key('sentry')
    end

    context 'with Sentry configured' do
      let(:template) do
        HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            praefect:
              logging:
                format: json
                sentryDsn: https://key@sentry.example.com/1
                sentryEnvironment: production
        ))))
      end

      let(:toml) { render_toml(template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl')) }

      it 'renders the Sentry settings in the sentry table and only Praefect keys in the logging table' do
        expect(toml['sentry']).to eq(
          'sentry_dsn' => 'https://key@sentry.example.com/1',
          'sentry_environment' => 'production'
        )
        expect(toml['logging']).to eq('format' => 'json')
      end
    end

    context 'with only a Sentry DSN configured' do
      let(:template) do
        HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            praefect:
              logging:
                sentryDsn: https://key@sentry.example.com/1
        ))))
      end

      it 'renders the sentry table with only the DSN, since the environment is optional' do
        expect(render_toml(template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl'))['sentry']).to eq(
          'sentry_dsn' => 'https://key@sentry.example.com/1'
        )
      end
    end

    context 'with only a Sentry environment configured' do
      let(:template) do
        HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            praefect:
              logging:
                sentryEnvironment: production
        ))))
      end

      it 'does not render a Sentry table, since Praefect only enables Sentry with a DSN' do
        expect(render_toml(template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl'))).not_to have_key('sentry')
      end
    end

    context 'with extraVolumes' do
      let(:values_with_extra_volumes) do
        YAML.safe_load(%(
          gitlab:
            praefect:
              extraVolumes: |-
                - name: {{ .Release.Name }}-extra
                  emptyDir: {}
        )).deep_merge(values_praefect_enabled)
      end

      let(:template) { HelmTemplate.new(values_with_extra_volumes) }

      it 'renders the templated volume exactly once in the StatefulSet' do
        volumes = template.dig('StatefulSet/test-praefect', 'spec', 'template', 'spec', 'volumes')

        expect(volumes.count { |volume| volume['name'] == 'test-extra' }).to eq(1)
      end
    end

    context 'with PostgreSQL SSL configured' do
      let(:values_with_postgresql_ssl) do
        YAML.safe_load(%(
          global:
            praefect:
              psql:
                sslMode: verify-full
            psql:
              ssl:
                secret: postgresql-ssl
                clientKey: client-key
                clientCertificate: client-certificate
                serverCA: server-ca
        )).deep_merge(values_praefect_enabled)
      end

      let(:template) { HelmTemplate.new(values_with_postgresql_ssl) }
      let(:statefulset) { template.dig('StatefulSet/test-praefect', 'spec', 'template', 'spec') }
      let(:praefect_container) { statefulset['containers'].find { |container| container['name'] == 'praefect' } }

      it 'configures the mounted certificates for a verified Praefect database connection' do
        database_config = template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl')

        expect(database_config).to include("sslmode = 'verify-full'")
        expect(database_config).to include("sslcert = '/etc/postgresql/ssl/client-certificate.pem'")
        expect(database_config).to include("sslkey = '/etc/postgresql/ssl/client-key.pem'")
        expect(database_config).to include("sslrootcert = '/etc/postgresql/ssl/server-ca.pem'")
      end

      it 'mounts the PostgreSQL SSL secret in the Praefect container' do
        expect(praefect_container['volumeMounts']).to include(
          'name' => 'postgresql-ssl-secrets',
          'mountPath' => '/etc/postgresql/ssl/',
          'readOnly' => true
        )
        expect(statefulset['volumes']).to include(
          a_hash_including(
            'name' => 'postgresql-ssl-secrets',
            'projected' => a_hash_including(
              'sources' => include(a_hash_including('secret' => a_hash_including('name' => 'postgresql-ssl')))
            )
          )
        )
      end

      context 'with a Praefect-specific SSL secret' do
        let(:values_with_postgresql_ssl) do
          super().deep_merge(YAML.safe_load(%(
            global:
              praefect:
                psql:
                  ssl:
                    secret: praefect-postgresql-ssl
                    clientKey: praefect-client-key
                    clientCertificate: praefect-client-certificate
                    serverCA: praefect-server-ca
          )))
        end

        it 'uses the Praefect override instead of the global PostgreSQL SSL secret' do
          ssl_volume = statefulset['volumes'].find { |volume| volume['name'] == 'postgresql-ssl-secrets' }

          expect(ssl_volume.dig('projected', 'sources', 0, 'secret', 'name')).to eq('praefect-postgresql-ssl')
        end
      end
    end

    context 'with the Praefect PostgreSQL SSL mode' do
      let(:global_ssl_values) do
        YAML.safe_load(%(
          global:
            psql:
              ssl:
                secret: postgresql-ssl
                clientKey: client-key
                clientCertificate: client-certificate
                serverCA: server-ca
        ))
      end

      let(:database_config) { template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl') }

      context 'set in the Praefect block' do
        let(:template) do
          HelmTemplate.new(values_praefect_enabled.deep_merge(global_ssl_values).deep_merge(YAML.safe_load(%(
            gitlab:
              praefect:
                psql:
                  sslMode: verify-full
          ))))
        end

        it 'renders the Praefect block value with the mounted certificates' do
          expect(database_config).to include("sslmode = 'verify-full'")
          expect(database_config).to include("sslcert = '/etc/postgresql/ssl/client-certificate.pem'")
          expect(database_config).to include("sslkey = '/etc/postgresql/ssl/client-key.pem'")
          expect(database_config).to include("sslrootcert = '/etc/postgresql/ssl/server-ca.pem'")
        end
      end

      context 'set in both the Praefect block and global.praefect.psql' do
        let(:template) do
          HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
            global:
              praefect:
                psql:
                  sslMode: require
            gitlab:
              praefect:
                psql:
                  sslMode: verify-full
          ))))
        end

        it 'renders the Praefect block value' do
          expect(database_config).to include("sslmode = 'verify-full'")
        end
      end

      context 'set only in global.praefect.psql' do
        let(:template) do
          HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
            global:
              praefect:
                psql:
                  sslMode: verify-ca
          ))))
        end

        it 'renders the global value' do
          expect(database_config).to include("sslmode = 'verify-ca'")
        end
      end

      context 'set nowhere' do
        let(:template) { HelmTemplate.new(values_praefect_enabled) }

        it 'renders disable' do
          expect(database_config).to include("sslmode = 'disable'")
        end
      end

      context 'empty in the Praefect block and global.praefect.psql' do
        let(:template) do
          HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
            global:
              praefect:
                psql:
                  sslMode: ''
            gitlab:
              praefect:
                psql:
                  sslMode: ''
          ))))
        end

        it 'renders an empty value for the driver to resolve' do
          expect(database_config).to include("sslmode = ''")
        end
      end
    end

    context 'without PostgreSQL SSL configured' do
      let(:statefulset) { template.dig('StatefulSet/test-praefect', 'spec', 'template', 'spec') }
      let(:praefect_container) { statefulset['containers'].find { |container| container['name'] == 'praefect' } }

      it 'does not configure or mount PostgreSQL certificates' do
        database_config = template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl')

        expect(database_config).to include("sslmode = 'disable'")
        expect(database_config).not_to include('sslcert =')
        expect(praefect_container['volumeMounts'].map { |mount| mount['name'] }).not_to include('postgresql-ssl-secrets')
        expect(statefulset['volumes'].map { |volume| volume['name'] }).not_to include('postgresql-ssl-secrets')
      end
    end

    context 'with probes' do
      def praefect_probes(template)
        container = template.find_container('StatefulSet/test-praefect', 'praefect')
        container.slice('startupProbe', 'livenessProbe', 'readinessProbe')
      end

      it 'sets gRPC probes on the plain internal port by default' do
        expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"

        probes = praefect_probes(template)
        expect(probes['startupProbe']).to eq(
          'grpc' => { 'port' => 8075 },
          'initialDelaySeconds' => 1,
          'periodSeconds' => 1,
          'timeoutSeconds' => 1,
          'successThreshold' => 1,
          'failureThreshold' => 60
        )
        expect(probes['livenessProbe']).to eq(
          'grpc' => { 'port' => 8075 },
          'initialDelaySeconds' => 0,
          'periodSeconds' => 10,
          'timeoutSeconds' => 3,
          'successThreshold' => 1,
          'failureThreshold' => 3
        )
        expect(probes['readinessProbe']).to eq(
          'grpc' => { 'port' => 8075 },
          'initialDelaySeconds' => 0,
          'periodSeconds' => 5,
          'timeoutSeconds' => 3,
          'successThreshold' => 1,
          'failureThreshold' => 3
        )
      end

      context 'with the startup probe enabled and delays set' do
        let(:template) do
          HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
            gitlab:
              praefect:
                statefulset:
                  livenessProbe:
                    initialDelaySeconds: 30
                  readinessProbe:
                    initialDelaySeconds: 15
          ))))
        end

        it 'sets the liveness and readiness delays to 0' do
          expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"

          probes = praefect_probes(template)
          expect(probes['livenessProbe']).to include('initialDelaySeconds' => 0)
          expect(probes['readinessProbe']).to include('initialDelaySeconds' => 0)
        end
      end

      context 'with the startup probe disabled and custom values' do
        let(:template) do
          HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
            gitlab:
              praefect:
                statefulset:
                  startupProbe:
                    enabled: false
                  livenessProbe:
                    initialDelaySeconds: 30
                    periodSeconds: 20
                  readinessProbe:
                    initialDelaySeconds: 15
                    failureThreshold: 6
          ))))
        end

        it 'omits the startup probe and honors the delays and overrides' do
          expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"

          probes = praefect_probes(template)
          expect(probes).not_to have_key('startupProbe')
          expect(probes['livenessProbe']).to include('initialDelaySeconds' => 30, 'periodSeconds' => 20)
          expect(probes['readinessProbe']).to include('initialDelaySeconds' => 15, 'failureThreshold' => 6)
        end
      end

      context 'with TLS enabled' do
        let(:template) do
          HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
            global:
              praefect:
                tls:
                  enabled: true
                  secretName: praefect-tls
          ))))
        end

        it 'probes the plain internal port' do
          expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"

          probes = praefect_probes(template)
          expect(probes.values.map { |probe| probe['grpc'] }.uniq).to eq([{ 'port' => 8075 }])
        end
      end
    end

    context 'with TLS enabled' do
      let(:template) do
        HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
          global:
            praefect:
              tls:
                enabled: true
                secretName: praefect-tls
        ))))
      end

      it 'projects every secret file that config.toml reads into praefect-secrets' do
        expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"

        praefect = template.find_container('StatefulSet/test-praefect', 'praefect')
        expect(praefect['volumeMounts']).to include('name' => 'praefect-secrets', 'mountPath' => '/etc/gitlab-secrets', 'readOnly' => true)

        config_toml = template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl')
        paths = config_toml.scan(%r{/etc/gitlab-secrets/([^"'\s]+)}).flatten.uniq
        expect(paths).to contain_exactly(
          'praefect/praefect_token', 'praefect/gitaly_token', 'praefect/db_password', 'praefect/praefect.crt', 'praefect/praefect.key'
        )
        expect(template.projected_item_paths('StatefulSet/test-praefect', 'praefect-secrets')).to include(*paths)
      end
    end

    context 'without replacing Gitaly' do
      let(:values_with_internal_gitaly) do
        YAML.safe_load(%(
          global:
            praefect:
              replaceInternalGitaly: false
              virtualStorages:
              - name: default-praefect
        )).deep_merge(values_praefect_enabled)
      end

      let(:template) { HelmTemplate.new(values_with_internal_gitaly) }

      it 'renders internal Gitaly resources' do
        internal_gitaly_resources.each do |r|
          expect(template.dig(r)).to be_truthy
        end
      end
    end

    context 'with multiple virtual storages' do
      let(:values_multiple_virtual_storages) do
        YAML.safe_load(%(
          global:
            praefect:
              virtualStorages:
              - name: default
                gitalyReplicas: 3
              - name: vs2
                gitalyReplicas: 3
        )).deep_merge(values_praefect_enabled)
      end

      let(:gitaly_resources_with_multiple_storages) do
        [
          'PodDisruptionBudget/test-gitaly-vs2',
          'Service/test-gitaly-vs2',
          'StatefulSet/test-gitaly-vs2'
        ].concat(gitaly_resources_with_praefect)
      end

      let(:template) { HelmTemplate.new(values_multiple_virtual_storages) }

      it 'templates successfully' do
        expect(template.exit_code).to eq(0)
      end

      it 'generates Gitaly resources per virtual storage' do
        gitaly_resources_with_multiple_storages.each do |r|
          expect(template.dig(r)).to be_truthy
        end
      end
    end

    context 'with custom defaultReplicationFactors' do
      let(:values_custom_defaultreplicationfactor) do
        YAML.safe_load(%(
          global:
            praefect:
              virtualStorages:
              - name: default
                gitalyReplicas: 5
                maxUnavailable: 2
                defaultReplicationFactor: 3
              - name: secondary
                gitalyReplicas: 4
                maxUnavailable: 1
                defaultReplicationFactor: 2
        )).deep_merge(values_praefect_enabled)
      end

      let(:template) { HelmTemplate.new(values_custom_defaultreplicationfactor) }

      it 'templates successfully' do
        expect(template.exit_code).to eq(0)
      end

      it 'correctly specifies the defaultReplicationFactors' do
        vs1_selection = "name = 'default'\n" \
                        "default_replication_factor = 3"

        vs2_selection = "name = 'secondary'\n" \
                        "default_replication_factor = 2"

        expect(template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl')).to include(vs1_selection)
        expect(template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl')).to include(vs2_selection)
      end
    end

    context 'with separate_database_metrics false' do
      let(:values_separate_db_metrics) do
        YAML.safe_load(%(
          gitlab:
            praefect:
              metrics:
                separate_database_metrics: false
        )).deep_merge(values_praefect_enabled)
      end

      let(:template) { HelmTemplate.new(values_separate_db_metrics) }

      it 'templates successfully' do
        expect(template.exit_code).to eq(0)
      end

      it 'disables prometheus_exclude_database_from_default_metrics' do
        expect(template.dig('ConfigMap/test-praefect', 'data', 'config.toml.tpl')).to include('prometheus_exclude_database_from_default_metrics = false')
      end
    end

    context 'When customer provides additional labels' do
      let(:values) do
        YAML.safe_load(%(
          global:
            common:
              labels:
                global: global
                foo: global
            pod:
              labels:
                global_pod: true
            service:
              labels:
                global_service: true
          gitlab:
            praefect:
              common:
                labels:
                  global: praefect
                  praefect: praefect
              podLabels:
                pod: true
                global: pod
              serviceLabels:
                service: true
                global: service
        )).deep_merge(values_praefect_enabled)
      end

      it 'Populates the additional labels in the expected manner' do
        t = HelmTemplate.new(values)
        expect(t.exit_code).to eq(0), "Unexpected error code #{t.exit_code} -- #{t.stderr}"
        expect(t.dig('ConfigMap/test-praefect', 'metadata', 'labels')).to include('global' => 'praefect')
        expect(t.dig('PodDisruptionBudget/test-praefect', 'metadata', 'labels')).to include('global' => 'praefect')
        expect(t.dig('Service/test-praefect', 'metadata', 'labels')).to include('global' => 'service')
        expect(t.dig('Service/test-praefect', 'metadata', 'labels')).to include('foo' => 'global')
        expect(t.dig('Service/test-praefect', 'metadata', 'labels')).to include('global_service' => 'true')
        expect(t.dig('Service/test-praefect', 'metadata', 'labels')).to include('service' => 'true')
        expect(t.dig('Service/test-praefect', 'metadata', 'labels')).not_to include('global' => 'global')
        expect(t.dig('StatefulSet/test-praefect', 'metadata', 'labels')).to include('foo' => 'global')
        expect(t.dig('StatefulSet/test-praefect', 'metadata', 'labels')).to include('global' => 'praefect')
        expect(t.dig('StatefulSet/test-praefect', 'metadata', 'labels')).not_to include('global' => 'global')
        expect(t.dig('StatefulSet/test-praefect', 'spec', 'template', 'metadata', 'labels')).to include('global' => 'pod')
        expect(t.dig('StatefulSet/test-praefect', 'spec', 'template', 'metadata', 'labels')).to include('global_pod' => 'true')
        expect(t.dig('StatefulSet/test-praefect', 'spec', 'template', 'metadata', 'labels')).to include('pod' => 'true')
      end
    end

    context 'Service port names' do
      it 'prefixes the gRPC port with tcp- for Istio protocol selection' do
        expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
        ports = template.dig('Service/test-praefect', 'spec', 'ports').map { |port| port['name'] }
        expect(ports).to include('tcp-praefect')
        expect(ports).not_to include('grpc-praefect')
      end

      context 'with TLS enabled' do
        let(:template) do
          HelmTemplate.new(values_praefect_enabled.deep_merge(YAML.safe_load(%(
            global:
              praefect:
                tls:
                  enabled: true
                  secretName: praefect-tls
          ))))
        end

        it 'prefixes the TLS port with tls- and keeps the gRPC port as tcp-' do
          expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
          ports = template.dig('Service/test-praefect', 'spec', 'ports').map { |port| port['name'] }
          expect(ports).to include('tls-praefect', 'tcp-praefect')
          expect(ports).not_to include('grpc-praefect')
        end
      end
    end
  end
end
