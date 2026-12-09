require 'spec_helper'
require 'helm_template_helper'
require 'runtime_template_helper'
require 'yaml'
require 'hash_deep_merge'

describe 'gitlab-shell configuration' do
  let(:t) { HelmTemplate.new(values) }
  let(:default_values) do
    HelmTemplate.with_defaults(%(
      global: {}
      gitlab:
        gitlab-shell:
          networkpolicy:
            enabled: true
          serviceAccount:
            enabled: true
            create: true
    ))
  end

  def expect_successful_exit_code
    expect(t.exit_code).to eq(0), "Unexpected error code #{t.exit_code} -- #{t.stderr}"
  end

  describe 'probes' do
    let(:container) { t.find_container('Deployment/test-gitlab-shell', 'gitlab-shell') }

    context 'with OpenSSH' do
      let(:values) { default_values }

      it 'checks the SSH port for readiness and sets no liveness probe' do
        expect_successful_exit_code
        expect(container).not_to have_key('livenessProbe')
        expect(container['readinessProbe']).to include('tcpSocket' => { 'port' => 2222 })
      end
    end

    context 'with gitlab-sshd' do
      let(:values) do
        default_values.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              sshDaemon: "gitlab-sshd"
        )))
      end

      it 'uses the HTTP health endpoints' do
        expect_successful_exit_code
        expect(container['livenessProbe']).to include('httpGet' => { 'port' => 9122, 'path' => '/health' })
        expect(container['readinessProbe']).to include('httpGet' => { 'port' => 9122, 'path' => '/start' })
      end
    end
  end

  context 'when service.type is LoadBalancer' do
    let(:values) do
      default_values.deep_merge(YAML.safe_load(%(
        gitlab:
          gitlab-shell:
            service:
              type: LoadBalancer
      )))
    end

    it 'renders the type' do
      expect_successful_exit_code

      expect(t.dig('Service/test-gitlab-shell', 'spec', 'type')).to eq('LoadBalancer')
      expect(t.dig('Service/test-gitlab-shell', 'spec').keys).to_not include('allocateLoadBalancerNodePorts')
    end

    context 'when allocateLoadBalancerNodePorts is set' do
      let(:values) do
        default_values.deep_merge(YAML.safe_load(%(
        gitlab:
          gitlab-shell:
            service:
              type: LoadBalancer
              allocateLoadBalancerNodePorts: false
        )))
      end

      it 'renders allocateLoadBalancerNodePorts' do
        expect_successful_exit_code

        expect(t.dig('Service/test-gitlab-shell', 'spec', 'type')).to eq('LoadBalancer')
        expect(t.dig('Service/test-gitlab-shell', 'spec', 'allocateLoadBalancerNodePorts')).to be(false)
      end
    end
  end

  context 'when the traefik ingress provider is enabled' do
    let(:traefik_values) do
      default_values.deep_merge(YAML.safe_load(%(
        global:
          ingress:
            provider: traefik
      )))
    end

    let(:route_spec) { t.dig('IngressRouteTCP/test-gitlab-shell', 'spec') }

    context 'with default values' do
      let(:values) { traefik_values }

      # With no class configured the field is omitted rather than rendered empty.
      # A default Traefik install leaves providers.kubernetescrd.ingressClass
      # empty, so a classless route is processed; rendering an empty string would
      # instead be dropped by a scoped provider.
      it 'omits ingressClassName' do
        expect_successful_exit_code

        expect(route_spec).not_to have_key('ingressClassName')
      end
    end

    context 'when global.ingress.class is set' do
      let(:values) do
        traefik_values.deep_merge(YAML.safe_load(%(
          global:
            ingress:
              class: global-class
        )))
      end

      it 'inherits the global ingress class' do
        expect_successful_exit_code

        expect(route_spec['ingressClassName']).to eq('global-class')
      end
    end

    context 'when gitlab-shell.traefik.ingressClassName is set' do
      let(:values) do
        traefik_values.deep_merge(YAML.safe_load(%(
          global:
            ingress:
              class: global-class
          gitlab:
            gitlab-shell:
              traefik:
                ingressClassName: shell-class
        )))
      end

      it 'prefers the gitlab-shell specific class over the global default' do
        expect_successful_exit_code

        expect(route_spec['ingressClassName']).to eq('shell-class')
      end
    end
  end

  context 'when gitlab-sshd is enabled' do
    using RSpec::Parameterized::TableSyntax

    let(:proxy_protocol) { true }
    let(:proxy_policy) { "require" }
    let(:proxy_header_timeout) { "1s" }
    let(:grace_period) { 30 }
    let(:client_alive_interval) { 15 }
    let(:login_grace_time) { 60 }

    let(:values) do
      default_values.deep_merge(YAML.safe_load(%(
        gitlab:
          gitlab-shell:
            sshDaemon: "gitlab-sshd"
            deployment:
              terminationGracePeriodSeconds: #{grace_period}
            config:
              clientAliveInterval: #{client_alive_interval}
              proxyProtocol: #{proxy_protocol}
              proxyPolicy: #{proxy_policy}
              proxyHeaderTimeout: #{proxy_header_timeout}
              loginGraceTime: #{login_grace_time}
      )))
    end

    let(:config) { t.dig('ConfigMap/test-gitlab-shell', 'data', 'config.yml.tpl') }

    let(:rendered_config) do
      rendered = RuntimeTemplate.gomplate(raw_template: config)
      YAML.safe_load(rendered, aliases: true)
    end

    it 'renders gitlab-sshd config' do
      expect_successful_exit_code

      expect(rendered_config['sshd']['proxy_protocol']).to eq(proxy_protocol)
      expect(rendered_config['sshd']['proxy_policy']).to eq(proxy_policy)
      expect(rendered_config['sshd']['client_alive_interval']).to eq(client_alive_interval)
      expect(rendered_config['sshd']['proxy_header_timeout']).to eq(proxy_header_timeout)
      expect(rendered_config['sshd']['login_grace_time']).to eq(login_grace_time)

      expect(rendered_config['sshd']['ciphers']).to be_empty
      expect(rendered_config['sshd']['kex_algorithms']).to be_empty
      expect(rendered_config['sshd']['macs']).to be_empty
      expect(rendered_config['sshd']['public_key_algorithms']).to be_empty
    end

    it 'sets 5 seconds smaller grace period' do
      expect(rendered_config['sshd']['grace_period']).to eq(grace_period - 5)
    end

    context 'when algorithms are configured' do
      let(:values) do
        default_values.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              sshDaemon: "gitlab-sshd"
              deployment:
                terminationGracePeriodSeconds: #{grace_period}
              config:
                clientAliveInterval: #{client_alive_interval}
                proxyProtocol: #{proxy_protocol}
                proxyPolicy: #{proxy_policy}
                proxyHeaderTimeout: #{proxy_header_timeout}
                loginGraceTime: #{login_grace_time}
                ciphers:
                  - aes128-gcm@openssh.com
                kexAlgorithms:
                  - curve25519-sha256
                macs:
                  - hmac-sha2-256-etm@openssh.com
                publicKeyAlgorithms:
                  - ssh-rsa
        )))
      end

      it 'renders gitlab-sshd config' do
        expect_successful_exit_code

        expect(rendered_config['sshd']['ciphers']).to eq(['aes128-gcm@openssh.com'])
        expect(rendered_config['sshd']['kex_algorithms']).to eq(['curve25519-sha256'])
        expect(rendered_config['sshd']['macs']).to eq(['hmac-sha2-256-etm@openssh.com'])
        expect(rendered_config['sshd']['public_key_algorithms']).to eq(['ssh-rsa'])
      end
    end
  end

  context 'when PROXY protocol is set' do
    using RSpec::Parameterized::TableSyntax

    where(:ssh_daemon, :in_proxy_protocol, :out_proxy_protocol, :proxy_policy, :expected_suffix) do
      "openssh"     | false | false | "use"     | "::"
      "openssh"     | true  | false | "use"     | ":PROXY:"
      "openssh"     | true  | true  | "use"     | ":PROXY:PROXY"
      "openssh"     | false | true  | "use"     | "::PROXY"

      "gitlab-sshd" | false | false | "use"     | "::PROXY"
      "gitlab-sshd" | true  | false | "use"     | ":PROXY:PROXY"
      "gitlab-sshd" | true  | true  | "use"     | ":PROXY:PROXY"
      "gitlab-sshd" | false | true  | "use"     | "::PROXY"

      "gitlab-sshd" | true  | true  | "require" | ":PROXY:PROXY"
      "gitlab-sshd" | true  | false | "require" | ":PROXY:PROXY"

      "gitlab-sshd" | true  | true  | "ignore"  | ":PROXY:PROXY"
      "gitlab-sshd" | true  | false | "ignore"  | ":PROXY:PROXY"

      "gitlab-sshd" | true  | false | "reject"  | ":PROXY:"
      # out_proxy_protocol = false and "reject" case handled by checkConfig
    end

    with_them do
      let(:values) do
        default_values.deep_merge(YAML.safe_load(%(
          global:
            shell:
              tcp:
                proxyProtocol: #{in_proxy_protocol}
          gitlab:
            gitlab-shell:
              sshDaemon: "#{ssh_daemon}"
              config:
                proxyProtocol: #{out_proxy_protocol}
                proxyPolicy: #{proxy_policy}
        )))
      end

      it 'should render NGINX ingress TCP data correctly' do
        expect_successful_exit_code

        data = t.dig('ConfigMap/test-nginx-ingress-tcp', 'data')

        expect(data.keys).to eq(['22'])
        expect(data['22']).to eq("default/test-gitlab-shell:22#{expected_suffix}")
      end
    end
  end

  context 'When customer provides additional labels' do
    let(:values) do
      default_values.deep_merge(YAML.safe_load(%(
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
          gitlab-shell:
            common:
              labels:
                global: shell
                shell: shell
            podLabels:
              pod: true
              global: pod
            serviceLabels:
              service: true
              global: service
      )))
    end

    it 'Populates the additional labels in the expected manner' do
      expect_successful_exit_code

      expect(t.dig('ConfigMap/test-gitlab-shell', 'metadata', 'labels')).to include('global' => 'shell')
      expect(t.dig('Deployment/test-gitlab-shell', 'metadata', 'labels')).to include('foo' => 'global')
      expect(t.dig('Deployment/test-gitlab-shell', 'metadata', 'labels')).to include('global' => 'shell')
      expect(t.dig('Deployment/test-gitlab-shell', 'metadata', 'labels')).not_to include('global' => 'global')
      expect(t.dig('Deployment/test-gitlab-shell', 'spec', 'template', 'metadata', 'labels')).to include('global' => 'pod')
      expect(t.dig('Deployment/test-gitlab-shell', 'spec', 'template', 'metadata', 'labels')).to include('pod' => 'true')
      expect(t.dig('Deployment/test-gitlab-shell', 'spec', 'template', 'metadata', 'labels')).to include('global_pod' => 'true')
      expect(t.dig('HorizontalPodAutoscaler/test-gitlab-shell', 'metadata', 'labels')).to include('global' => 'shell')
      expect(t.dig('NetworkPolicy/test-gitlab-shell-v1', 'metadata', 'labels')).to include('global' => 'shell')
      expect(t.dig('PodDisruptionBudget/test-gitlab-shell', 'metadata', 'labels')).to include('global' => 'shell')
      expect(t.dig('Service/test-gitlab-shell', 'metadata', 'labels')).to include('global' => 'service')
      expect(t.dig('Service/test-gitlab-shell', 'metadata', 'labels')).to include('global_service' => 'true')
      expect(t.dig('Service/test-gitlab-shell', 'metadata', 'labels')).to include('service' => 'true')
      expect(t.dig('Service/test-gitlab-shell', 'metadata', 'labels')).not_to include('global' => 'global')
      expect(t.dig('ServiceAccount/test-gitlab-shell', 'metadata', 'labels')).to include('global' => 'shell')
    end
  end

  context 'for LFS Pure SSH protocol support' do
    let(:lfs_pure_ssh_protocol) { nil }

    let(:values) do
      vals = { 'gitlab' => { 'gitlab-shell' => { 'config' => { 'lfs' => {} } } } }
      vals['gitlab']['gitlab-shell']['config']['lfs']['pureSSHProtocol'] = lfs_pure_ssh_protocol unless lfs_pure_ssh_protocol.nil?

      default_values.deep_merge(vals)
    end

    let(:config) { t.dig('ConfigMap/test-gitlab-shell', 'data', 'config.yml.tpl') }

    let(:rendered_config) do
      rendered = RuntimeTemplate.gomplate(raw_template: config)
      YAML.safe_load(rendered, aliases: true)
    end

    context 'when unset' do
      it 'renders lfs.pure_ssh_protocol as disabled by default' do
        expect_successful_exit_code

        expect(rendered_config['lfs']['pure_ssh_protocol']).to eq(false)
      end
    end

    context 'when disabled' do
      let(:lfs_pure_ssh_protocol) { false }

      it 'renders lfs.pure_ssh_protocol as disabled' do
        expect_successful_exit_code

        expect(rendered_config['lfs']['pure_ssh_protocol']).to eq(false)
      end
    end

    context 'when enabled' do
      let(:lfs_pure_ssh_protocol) { true }

      it 'renders lfs.pure_ssh_protocol as enabled' do
        expect_successful_exit_code

        expect(rendered_config['lfs']['pure_ssh_protocol']).to eq(true)
      end
    end
  end

  context 'for PAT' do
    let(:enabled) { nil }
    let(:allowed_scopes) { nil }

    let(:values) do
      vals = { 'gitlab' => { 'gitlab-shell' => { 'config' => { 'pat' => {} } } } }
      vals['gitlab']['gitlab-shell']['config']['pat']['enabled'] = enabled unless enabled.nil?
      vals['gitlab']['gitlab-shell']['config']['pat']['allowedScopes'] = allowed_scopes unless allowed_scopes.nil?

      default_values.deep_merge(vals)
    end

    let(:config) { t.dig('ConfigMap/test-gitlab-shell', 'data', 'config.yml.tpl') }

    let(:rendered_config) do
      rendered = RuntimeTemplate.gomplate(raw_template: config)
      YAML.safe_load(rendered, aliases: true)
    end

    context 'when unset' do
      it 'renders default settings for pat' do
        expect_successful_exit_code

        expect(rendered_config['pat']['enabled']).to eq(true)
        expect(rendered_config['pat']['allowed_scopes']).to eq([])
      end
    end

    context 'when PAT disabled' do
      let(:enabled) { false }

      it 'renders pat.enabled as disabled' do
        expect_successful_exit_code

        expect(rendered_config['pat']['enabled']).to eq(false)
        expect(rendered_config['pat']['allowed_scopes']).to eq([])
      end
    end

    context 'when PAT enabled' do
      let(:enabled) { true }

      it 'renders pat.enabled as enabled' do
        expect_successful_exit_code

        expect(rendered_config['pat']['enabled']).to eq(true)
        expect(rendered_config['pat']['allowed_scopes']).to eq([])
      end
    end

    context 'when PAT allowed_scopes are set' do
      let(:allowed_scopes) { ['read_repository', 'read_api'] }

      it 'renders pat.allowed_scopes' do
        expect_successful_exit_code

        expect(rendered_config['pat']['enabled']).to eq(true)
        expect(rendered_config['pat']['allowed_scopes']).to match_array(['read_repository', 'read_api'])
      end
    end
  end

  context 'for trusted user CA keys (instance-level SSH certificates)' do
    let(:config) { t.dig('ConfigMap/test-gitlab-shell', 'data', 'config.yml.tpl') }

    let(:rendered_config) do
      rendered = RuntimeTemplate.gomplate(raw_template: config)
      YAML.safe_load(rendered, aliases: true)
    end

    context 'when unset (default)' do
      let(:values) do
        default_values.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              sshDaemon: "gitlab-sshd"
        )))
      end

      it 'does not render trusted_user_ca_keys in sshd config' do
        expect_successful_exit_code

        expect(rendered_config['sshd']).not_to have_key('trusted_user_ca_keys')
      end

      it 'does not add CA keys source to projected volume' do
        expect_successful_exit_code

        volumes = t.dig('Deployment/test-gitlab-shell', 'spec', 'template', 'spec', 'volumes')
        init_secrets_volume = volumes.find { |v| v['name'] == 'shell-secrets' }
        secret_names = init_secrets_volume['projected']['sources'].map { |s| s.dig('secret', 'name') }
        expect(secret_names).not_to include('my-ca-keys-secret')
      end
    end

    context 'when secret is set but keys is empty' do
      let(:values) do
        default_values.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              sshDaemon: "gitlab-sshd"
              config:
                trustedUserCAKeys:
                  secret: my-ca-keys-secret
                  keys: []
        )))
      end

      it 'does not render trusted_user_ca_keys in sshd config' do
        expect_successful_exit_code

        expect(rendered_config['sshd']).not_to have_key('trusted_user_ca_keys')
      end

      it 'does not add CA keys source to projected volume' do
        expect_successful_exit_code

        volumes = t.dig('Deployment/test-gitlab-shell', 'spec', 'template', 'spec', 'volumes')
        init_secrets_volume = volumes.find { |v| v['name'] == 'shell-secrets' }
        secret_names = init_secrets_volume['projected']['sources'].map { |s| s.dig('secret', 'name') }
        expect(secret_names).not_to include('my-ca-keys-secret')
      end
    end

    context 'when secret is configured with keys' do
      let(:values) do
        default_values.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              sshDaemon: "gitlab-sshd"
              config:
                trustedUserCAKeys:
                  secret: my-ca-keys-secret
                  keys:
                    - ca1.pub
                    - ca2.pub
        )))
      end

      it 'renders trusted_user_ca_keys with correct file paths' do
        expect_successful_exit_code

        expect(rendered_config['sshd']['trusted_user_ca_keys']).to eq([
          '/etc/gitlab-secrets/ssh/trusted-ca-keys/ca1.pub',
          '/etc/gitlab-secrets/ssh/trusted-ca-keys/ca2.pub'
        ])
      end

      it 'includes trusted CA keys in the shell-secrets projected volume' do
        expect_successful_exit_code

        volumes = t.dig('Deployment/test-gitlab-shell', 'spec', 'template', 'spec', 'volumes')
        init_secrets_volume = volumes.find { |v| v['name'] == 'shell-secrets' }
        ca_source = init_secrets_volume['projected']['sources'].find do |s|
          s['secret']['name'] == 'my-ca-keys-secret'
        end
        expect(ca_source).not_to be_nil
        expect(ca_source['secret']['items']).to contain_exactly(
          { 'key' => 'ca1.pub', 'path' => 'ssh/trusted-ca-keys/ca1.pub' },
          { 'key' => 'ca2.pub', 'path' => 'ssh/trusted-ca-keys/ca2.pub' }
        )
      end

      it 'projects the CA keys at paths below the shell-secrets mount' do
        expect_successful_exit_code

        expect(t.projected_item_paths('Deployment/test-gitlab-shell', 'shell-secrets')).to include(
          'ssh/trusted-ca-keys/ca1.pub', 'ssh/trusted-ca-keys/ca2.pub'
        )
      end
    end
  end

  describe 'Topology Service client' do
    let(:config) { t.dig('ConfigMap/test-gitlab-shell', 'data', 'config.yml.tpl') }

    let(:rendered_config) do
      rendered = RuntimeTemplate.gomplate(raw_template: config)
      YAML.safe_load(rendered, aliases: true)
    end

    let(:rendered_config_text) { RuntimeTemplate.gomplate(raw_template: config) }

    def topology_values(shell_enabled:, cell_enabled:, cell_endpoint: :default)
      topology_service = { 'enabled' => shell_enabled }
      topology_service['cellEndpoint'] = cell_endpoint unless cell_endpoint == :default

      default_values.deep_merge(
        {
          'global' => {
            'appConfig' => {
              'cell' => {
                'enabled' => cell_enabled,
                'id' => 1,
                'topologyServiceClient' => {
                  'address' => 'topology-grpc.staging.runway.gitlab.net:443',
                  'tls' => { 'secret' => 'cell-1-staging-mtls-cert' }
                }
              }
            }
          },
          'gitlab' => {
            'gitlab-shell' => {
              'config' => { 'topologyService' => topology_service }
            }
          }
        }
      )
    end

    def topology_service_secret_source
      volumes = t.dig('Deployment/test-gitlab-shell', 'spec', 'template', 'spec', 'volumes')
      init_secrets_volume = volumes.find { |v| v['name'] == 'shell-secrets' }
      init_secrets_volume['projected']['sources'].find do |s|
        (s.dig('secret', 'items') || []).any? { |i| i['path'].to_s.include?('shell/topology-service') }
      end
    end

    context 'when GitLab Shell does not opt in (default)' do
      let(:values) { default_values }

      it 'does not render a topology_service block (protects self-managed/GDK)' do
        expect_successful_exit_code

        expect(rendered_config).not_to have_key('topology_service')
      end

      it 'does not add the topology service secret to the projected volume' do
        expect_successful_exit_code

        expect(topology_service_secret_source).to be_nil
      end
    end

    # GitLab Shell does not inherit the global setting; the topology service
    # client must be explicitly enabled via config.topologyService.enabled.
    context 'when the global topology service is configured but GitLab Shell does not opt in' do
      let(:values) { topology_values(shell_enabled: false, cell_enabled: true) }

      it 'does not render a topology_service block' do
        expect_successful_exit_code

        expect(rendered_config).not_to have_key('topology_service')
      end

      it 'does not add the topology service secret to the projected volume' do
        expect_successful_exit_code

        expect(topology_service_secret_source).to be_nil
      end
    end

    context 'when GitLab Shell opts in with global Cells enabled' do
      let(:values) { topology_values(shell_enabled: true, cell_enabled: true) }

      it 'renders the topology_service config with the mTLS section and default cell endpoint', :aggregate_failures do
        expect_successful_exit_code

        expect(rendered_config['topology_service']).to eq(
          'enabled' => true,
          'address' => 'topology-grpc.staging.runway.gitlab.net:443',
          'tls' => {
            'enabled' => true,
            'cert_file' => '/etc/gitlab-secrets/shell/topology-service/tls.crt',
            'key_file' => '/etc/gitlab-secrets/shell/topology-service/tls.key'
          },
          'cell_endpoint' => {
            'scheme' => 'https',
            'port' => 8181
          }
        )
        expect(rendered_config['topology_service']['cell_endpoint']['port']).to be_an(Integer)
        expect(rendered_config_text).to match(/scheme: "https"/)
        expect(rendered_config_text).to match(/port: 8181\b/)
      end

      context 'with a custom cell endpoint' do
        let(:values) do
          topology_values(
            shell_enabled: true,
            cell_enabled: true,
            cell_endpoint: { 'scheme' => 'http', 'port' => 8182 }
          )
        end

        it 'renders the custom cell endpoint', :aggregate_failures do
          expect_successful_exit_code

          expect(rendered_config['topology_service']['cell_endpoint']).to eq(
            'scheme' => 'http',
            'port' => 8182
          )
          expect(rendered_config['topology_service']['cell_endpoint']['port']).to be_an(Integer)
          expect(rendered_config_text).to match(/scheme: "http"/)
          expect(rendered_config_text).to match(/port: 8182\b/)
        end
      end

      it 'adds the topology service secret to the shell-secrets projected volume' do
        expect_successful_exit_code

        ts_source = topology_service_secret_source
        expect(ts_source).not_to be_nil
        expect(ts_source['secret']['name']).to eq('cell-1-staging-mtls-cert')
        expect(ts_source['secret']['items']).to contain_exactly(
          { 'key' => 'tls.crt', 'path' => 'shell/topology-service/tls.crt' },
          { 'key' => 'tls.key', 'path' => 'shell/topology-service/tls.key' }
        )
      end

      it 'projects the topology service certs at the paths read by the rendered config' do
        expect_successful_exit_code

        paths = t.projected_item_paths('Deployment/test-gitlab-shell', 'shell-secrets')
        expect(paths).to include('shell/topology-service/tls.crt', 'shell/topology-service/tls.key')
        expect(rendered_config['topology_service']['tls']['cert_file']).to eq('/etc/gitlab-secrets/shell/topology-service/tls.crt')
        expect(rendered_config['topology_service']['tls']['key_file']).to eq('/etc/gitlab-secrets/shell/topology-service/tls.key')
      end
    end

    # Separation of concerns: GitLab Shell can use the topology service without
    # mTLS. The global Cells setting drives mTLS, so when Cells is disabled the
    # client config omits the tls section and no certs are mounted or copied.
    context 'when GitLab Shell opts in with global Cells disabled' do
      let(:values) { topology_values(shell_enabled: true, cell_enabled: false) }

      it 'renders the topology_service config without the mTLS section', :aggregate_failures do
        expect_successful_exit_code

        expect(rendered_config['topology_service']).to eq(
          'enabled' => true,
          'address' => 'topology-grpc.staging.runway.gitlab.net:443',
          'cell_endpoint' => {
            'scheme' => 'https',
            'port' => 8181
          }
        )
        expect(rendered_config['topology_service']['cell_endpoint']['port']).to be_an(Integer)
      end

      it 'does not add the topology service secret to the projected volume' do
        expect_successful_exit_code

        expect(topology_service_secret_source).to be_nil
      end

      it 'does not project any topology service cert paths' do
        expect_successful_exit_code

        paths = t.projected_item_paths('Deployment/test-gitlab-shell', 'shell-secrets')
        expect(paths.grep(%r{shell/topology-service})).to be_empty
      end
    end

    context 'when GitLab Shell opts in without a topology service address' do
      let(:values) do
        default_values.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              config:
                topologyService:
                  enabled: true
                  cellEndpoint:
                    scheme: https
                    port: 8181
        )))
      end

      it 'fails rendering with a clear error about the missing address', :aggregate_failures do
        expect(t.exit_code).not_to eq(0)
        expect(t.stderr).to include('global.appConfig.cell.topologyServiceClient.address must be set')
      end
    end

    context 'when GitLab Shell opts in with an invalid cell endpoint' do
      context 'with an explicit null scheme' do
        using RSpec::Parameterized::TableSyntax

        where(:cell_enabled, :expected_error) do
          false | 'config.topologyService.cellEndpoint.scheme must be set'
          true  | 'config.topologyService.cellEndpoint.scheme must be set'
        end

        with_them do
          let(:values) do
            topology_values(
              shell_enabled: true,
              cell_enabled: cell_enabled,
              cell_endpoint: { 'scheme' => nil, 'port' => 8181 }
            )
          end

          it 'fails rendering with a clear error about the null scheme', :aggregate_failures do
            expect(t.exit_code).not_to eq(0)
            expect(t.stderr).to include(expected_error)
          end
        end
      end

      context 'with an explicit null port' do
        using RSpec::Parameterized::TableSyntax

        where(:cell_enabled, :expected_error) do
          false | 'config.topologyService.cellEndpoint.port must be set'
          true  | 'config.topologyService.cellEndpoint.port must be set'
        end

        with_them do
          let(:values) do
            topology_values(
              shell_enabled: true,
              cell_enabled: cell_enabled,
              cell_endpoint: { 'scheme' => 'https', 'port' => nil }
            )
          end

          it 'fails rendering with a clear error about the null port', :aggregate_failures do
            expect(t.exit_code).not_to eq(0)
            expect(t.stderr).to include(expected_error)
          end
        end
      end

      context 'with an out-of-range port' do
        let(:values) do
          topology_values(
            shell_enabled: true,
            cell_enabled: false,
            cell_endpoint: { 'scheme' => 'https', 'port' => 0 }
          )
        end

        it 'fails schema validation before rendering', :aggregate_failures do
          expect(t.exit_code).not_to eq(0)
          expect(t.stderr).to include('/config/topologyService/cellEndpoint/port')
        end
      end
    end
  end

  describe 'SSH host keys' do
    let(:values) { default_values }
    let(:pod_spec) { t.dig('Deployment/test-gitlab-shell', 'spec', 'template', 'spec') }
    let(:shell_container) { pod_spec['containers'].find { |c| c['name'] == 'gitlab-shell' } }

    it 'mounts the host keys from a dedicated volume and points KEYS_DIRECTORY at it', :aggregate_failures do
      expect_successful_exit_code

      host_keys_volume = pod_spec['volumes'].find { |v| v['name'] == 'shell-host-keys' }
      expect(host_keys_volume).not_to be_nil
      expect(host_keys_volume['secret']['secretName']).to eq('test-gitlab-shell-host-keys')
      expect(shell_container['volumeMounts']).to include(
        include('name' => 'shell-host-keys', 'mountPath' => '/etc/gitlab-ssh-host-keys', 'readOnly' => true)
      )
      expect(shell_container['env']).to include('name' => 'KEYS_DIRECTORY', 'value' => '/etc/gitlab-ssh-host-keys')
    end

    context 'with the openssh daemon' do
      let(:values) do
        default_values.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              sshDaemon: openssh
        )))
      end

      it 'configures HostKey directives from the host keys mount' do
        expect_successful_exit_code

        sshd_config = t.dig('ConfigMap/test-gitlab-shell-sshd', 'data', 'sshd_config')
        %w[rsa ecdsa ed25519].each do |type|
          expect(sshd_config).to match(%r{^HostKey /etc/gitlab-ssh-host-keys/ssh_host_#{type}_key$})
        end
      end

      context 'with supplemental configuration' do
        let(:values) do
          default_values.deep_merge(
            'gitlab' => {
              'gitlab-shell' => { 'sshDaemon' => 'openssh', 'opensshd' => { 'supplemental_config' => supplemental_config } }
            }
          )
        end

        let(:sshd_config) { t.dig('ConfigMap/test-gitlab-shell-sshd', 'data', 'sshd_config') }
        let(:host_keys) { sshd_config.lines.map(&:strip).grep(/\AHostKey\s/i) }

        context 'without HostKey directives' do
          let(:supplemental_config) { 'HostKeyAlgorithms +ssh-rsa' }

          it 'keeps the default HostKey directives' do
            expect_successful_exit_code

            expect(host_keys).to eq(%w[rsa ecdsa ed25519].map { |type| "HostKey /etc/gitlab-ssh-host-keys/ssh_host_#{type}_key" })
            expect(sshd_config).to include('HostKeyAlgorithms +ssh-rsa')
          end
        end

        context 'with HostKey directives for the keys of the Secret' do
          let(:supplemental_config) do
            <<~CONFIG.chomp
              HostKey /etc/ssh/ssh_host_ed25519_key
              hostkey /etc/gitlab-secrets/ssh/ssh_host_ecdsa_key
              HostCertificate /etc/ssh/ssh_host_ed25519_key-cert.pub
            CONFIG
          end

          it 'replaces the default HostKey directives and points them at the mount' do
            expect_successful_exit_code

            expect(host_keys).to eq([
              'HostKey /etc/gitlab-ssh-host-keys/ssh_host_ed25519_key',
              'hostkey /etc/gitlab-ssh-host-keys/ssh_host_ecdsa_key'
            ])
            expect(sshd_config).to include('HostCertificate /etc/ssh/ssh_host_ed25519_key-cert.pub')
          end
        end

        context 'with a HostKey directive for another key' do
          let(:supplemental_config) { 'HostKey /etc/ssh/custom/my_key' }

          it 'keeps its path and replaces the default HostKey directives' do
            expect_successful_exit_code

            expect(host_keys).to eq(['HostKey /etc/ssh/custom/my_key'])
          end
        end
      end
    end

    context 'with the gitlab-sshd daemon' do
      let(:values) do
        default_values.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              sshDaemon: gitlab-sshd
        )))
      end

      # A Secret volume holds the keys in a timestamped directory, linked through `..data`.
      it 'lists each host key once, from the top level of the Secret volume' do
        expect_successful_exit_code

        Dir.mktmpdir do |keys|
          data = File.join(keys, '..2026_01_01_00_00_00.000000000')
          Dir.mkdir(data)
          %w[ssh_host_rsa_key ssh_host_rsa_key.pub ssh_host_ed25519_key].each do |name|
            File.write(File.join(data, name), 'key')
            File.symlink(File.join('..data', name), File.join(keys, name))
          end
          File.symlink(File.basename(data), File.join(keys, '..data'))

          config = t.dig('ConfigMap/test-gitlab-shell', 'data', 'config.yml.tpl')
          rendered = YAML.safe_load(RuntimeTemplate.gomplate(raw_template: config, env: { 'KEYS_DIRECTORY' => keys }))
          expect(rendered['sshd']['host_key_files']).to contain_exactly(
            File.join(keys, 'ssh_host_ed25519_key'), File.join(keys, 'ssh_host_rsa_key')
          )
        end
      end
    end
  end

  describe 'metrics service' do
    let(:main_svc) { 'Service/test-gitlab-shell' }
    let(:metrics_svc) { 'Service/test-gitlab-shell-metrics' }

    # Metrics are only collectable from gitlab-sshd, and `checkConfig` refuses to
    # render when they are enabled for OpenSSH.
    let(:metrics_enabled) do
      default_values.deep_merge(YAML.safe_load(%(
        gitlab:
          gitlab-shell:
            sshDaemon: gitlab-sshd
            metrics:
              enabled: true
      )))
    end

    # Regression guard rather than a driver for the split: this already held when
    # metrics shared the main Service.
    context 'when metrics are disabled (default)' do
      let(:values) { default_values }

      it 'renders no metrics service' do
        expect_successful_exit_code

        expect(t.resource_exists?(metrics_svc)).to be false
      end
    end

    context 'when metrics are enabled' do
      let(:values) { metrics_enabled }

      it 'renders a dedicated ClusterIP service carrying only the metrics port' do
        expect_successful_exit_code

        expect(t.dig(metrics_svc, 'spec', 'type')).to eq('ClusterIP')
        expect(t.dig(metrics_svc, 'spec', 'ports')).to eq(
          [
            {
              'port' => 9122,
              'targetPort' => 'http-metrics',
              'protocol' => 'TCP',
              'name' => 'http-metrics'
            }
          ]
        )
      end

      it 'points the metrics service at the gitlab-shell pods' do
        expect_successful_exit_code

        expect(t.dig(metrics_svc, 'spec', 'selector')).to include(
          'app' => 'gitlab-shell',
          'release' => 'test'
        )
      end

      it 'marks the metrics service so the ServiceMonitor can select it' do
        expect_successful_exit_code

        expect(t.labels(metrics_svc)).to include('gitlab.com/metrics-service' => 'true')
      end

      # Backward compatibility: the pre-split Service carried both ports, and
      # service.renderMetricsPort defaults to true so existing scrape setups and
      # NodePort allocations survive the split. Flip it to false to drop the port.
      it 'publishes metrics on the main service by default' do
        expect_successful_exit_code

        expect(t.dig(main_svc, 'spec', 'ports').map { |port| port['name'] }).to contain_exactly('http-metrics', 'ssh')
      end

      # Pod annotations and PodMonitors scrape the container port directly, and
      # must keep working.
      it 'keeps the metrics container port on the pod' do
        expect_successful_exit_code

        container = t.find_container('Deployment/test-gitlab-shell', 'gitlab-shell')
        expect(container['ports'].map { |port| port['name'] }).to include('http-metrics', 'ssh')
      end
    end

    context 'when metrics are enabled and service.type is LoadBalancer' do
      let(:values) do
        metrics_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              service:
                type: LoadBalancer
                renderMetricsPort: false
        )))
      end

      it 'publishes only SSH through the load balancer' do
        expect_successful_exit_code

        expect(t.dig(main_svc, 'spec', 'type')).to eq('LoadBalancer')
        expect(t.dig(main_svc, 'spec', 'ports').map { |port| port['name'] }).to contain_exactly('ssh')
      end

      it 'keeps the metrics service internal to the cluster' do
        expect_successful_exit_code

        expect(t.dig(metrics_svc, 'spec', 'type')).to eq('ClusterIP')
      end
    end

    context 'when service.metrics.type is LoadBalancer' do
      let(:values) do
        metrics_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              service:
                metrics:
                  type: LoadBalancer
        )))
      end

      it 'exposes the metrics service through the load balancer with the default external traffic policy' do
        expect_successful_exit_code

        expect(t.dig(metrics_svc, 'spec', 'type')).to eq('LoadBalancer')
        expect(t.dig(metrics_svc, 'spec', 'externalTrafficPolicy')).to eq('Cluster')
      end
    end

    context 'when service.metrics.type is LoadBalancer with externalTrafficPolicy Local' do
      let(:values) do
        metrics_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              service:
                metrics:
                  type: LoadBalancer
                  externalTrafficPolicy: Local
        )))
      end

      it 'renders the load balancer type and the local external traffic policy' do
        expect_successful_exit_code

        expect(t.dig(metrics_svc, 'spec', 'type')).to eq('LoadBalancer')
        expect(t.dig(metrics_svc, 'spec', 'externalTrafficPolicy')).to eq('Local')
      end
    end

    context 'when service.metrics.type is explicitly ClusterIP' do
      let(:values) do
        metrics_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              service:
                metrics:
                  type: ClusterIP
        )))
      end

      it 'renders no external traffic policy' do
        expect_successful_exit_code

        expect(t.dig(metrics_svc, 'spec', 'type')).to eq('ClusterIP')
        expect(t.dig(metrics_svc, 'spec')).not_to include('externalTrafficPolicy')
      end
    end

    context 'when metrics are enabled and service.renderMetricsPort is false' do
      let(:values) do
        metrics_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              service:
                renderMetricsPort: false
        )))
      end

      it 'removes the metrics port from the main service' do
        expect_successful_exit_code

        expect(t.dig(main_svc, 'spec', 'ports').map { |port| port['name'] }).to contain_exactly('ssh')
      end

      it 'keeps rendering the dedicated metrics service' do
        expect_successful_exit_code

        expect(t.resource_exists?(metrics_svc)).to be true
      end
    end

    context 'when metrics are disabled and service.renderMetricsPort is true' do
      let(:values) do
        metrics_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              service:
                renderMetricsPort: true
              metrics:
                enabled: false
        )))
      end

      it 'renders neither the metrics port nor the metrics service' do
        expect_successful_exit_code

        expect(t.dig(main_svc, 'spec', 'ports').map { |port| port['name'] }).to contain_exactly('ssh')
        expect(t.resource_exists?(metrics_svc)).to be false
      end
    end

    context 'when the ServiceMonitor is enabled' do
      let(:values) do
        metrics_enabled.deep_merge(YAML.safe_load(%(
          global:
            monitoring:
              enabled: true
          gitlab:
            gitlab-shell:
              metrics:
                serviceMonitor:
                  enabled: true
        )))
      end

      let(:service_monitor) { t['ServiceMonitor/test-gitlab-shell'] }

      it 'keeps selecting the main service and skips the metrics service' do
        expect_successful_exit_code

        expect(service_monitor).not_to be_nil
        expect(service_monitor.dig('spec', 'selector', 'matchLabels')).not_to include('gitlab.com/metrics-service')
        expect(service_monitor.dig('spec', 'selector', 'matchExpressions')).to contain_exactly(
          { 'key' => 'gitlab.com/metrics-service', 'operator' => 'DoesNotExist' }
        )
        expect(service_monitor.dig('spec', 'endpoints').first['port']).to eq('http-metrics')
      end

      context 'when service.renderMetricsPort is false' do
        let(:values) do
          super().deep_merge(YAML.safe_load(%(
            gitlab:
              gitlab-shell:
                service:
                  renderMetricsPort: false
          )))
        end

        it 'selects the metrics service instead of every gitlab-shell service' do
          expect_successful_exit_code

          expect(service_monitor.dig('spec', 'selector', 'matchLabels')).to include(
            'gitlab.com/metrics-service' => 'true'
          )
          expect(service_monitor.dig('spec', 'selector')).not_to include('matchExpressions')
          expect(service_monitor.dig('spec', 'endpoints').first['port']).to eq('http-metrics')
        end
      end
    end

    context 'When customer provides additional labels and annotations' do
      let(:values) do
        metrics_enabled.deep_merge(YAML.safe_load(%(
          global:
            common:
              labels:
                global_label: global
            service:
              labels:
                global_service_label: global
              annotations:
                global_service_annotation: global
          gitlab:
            gitlab-shell:
              common:
                labels:
                  chart_label: chart
              serviceLabels:
                shell_service_label: shell
        )))
      end

      it 'Populates the additional labels and annotations on the metrics service' do
        expect_successful_exit_code

        expect(t.labels(metrics_svc)).to include(
          'global_label' => 'global',
          'chart_label' => 'chart',
          'global_service_label' => 'global',
          'shell_service_label' => 'shell',
          'gitlab.com/metrics-service' => 'true'
        )
        expect(t.annotations(metrics_svc)).to include('global_service_annotation' => 'global')
      end
    end

    context 'when gitlab-shell is disabled but metrics are enabled' do
      let(:values) do
        metrics_enabled.deep_merge(YAML.safe_load(%(
          gitlab:
            gitlab-shell:
              enabled: false
        )))
      end

      it 'renders neither service' do
        expect_successful_exit_code

        expect(t.resource_exists?(main_svc)).to be false
        expect(t.resource_exists?(metrics_svc)).to be false
      end
    end

    # When the fullname hits the 63-char limit, appending `-metrics` before
    # truncation would clip the suffix away and produce a name identical to the
    # main service. The suffix must be preserved inside the limit instead.
    context 'when the fullname would exceed the 63 character limit' do
      let(:values) do
        metrics_enabled.deep_merge(YAML.safe_load("gitlab:\n  gitlab-shell:\n    nameOverride: #{'p' * 60}"))
      end

      # fullname = "test-" + 60 chars = 65, char-truncated to 63 by `fullname`.
      let(:main_svc_name) { "Service/test-#{'p' * 58}" }
      let(:metrics_svc_name) { t.resources('metrics').first }

      it 'keeps the metrics suffix intact within the 63 character limit' do
        expect_successful_exit_code

        metrics_name = t.dig(metrics_svc_name, 'metadata', 'name')

        expect(metrics_name.length).to be <= 63
        expect(metrics_name).to end_with('-metrics')
      end

      it 'does not collide with the main service' do
        expect_successful_exit_code

        expect(t.resource_exists?(main_svc_name)).to be true
        expect(t.dig(main_svc_name, 'metadata', 'name'))
          .not_to eq(t.dig(metrics_svc_name, 'metadata', 'name'))
      end
    end
  end
end
