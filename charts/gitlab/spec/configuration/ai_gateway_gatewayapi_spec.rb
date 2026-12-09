# frozen_string_literal: true

require 'spec_helper'
require 'helm_template_helper'
require 'yaml'
require 'hash_deep_merge'

# Covers the AI Gateway listeners added to the chart-managed Gateway, the hostname helpers
# (`gitlab.ai-gateway.hostname` and `gitlab.ai-gateway.grpcHostname`) that feed them, and the
# routes of the `ai-gateway` subchart that attach to them. Generic listener behavior (shared
# certificate, port, external TLS termination) is covered for all listeners in `gatewayapi_spec.rb`.
describe 'AI Gateway with Gateway API' do
  let(:default_values) do
    HelmTemplate.with_defaults(%(
      nginx-ingress:
        enabled: false

      global:
        gatewayApi:
          enabled: true
          installEnvoy: true
    ))
  end

  let(:install_values) do
    YAML.safe_load(%(
      ai-gateway:
        install: true
    ))
  end

  let(:values) { default_values.deep_merge(install_values) }
  let(:template) { HelmTemplate.new(values) }
  let(:gateway) { template['Gateway/test-gw'] }
  let(:listeners) { gateway['spec']['listeners'].to_h { |listener| [listener['name'], listener] } }
  let(:web_listener) { listeners['ai-gateway-web'] }
  let(:grpc_listener) { listeners['ai-gateway-grpc'] }
  let(:web_route) { template['HTTPRoute/test-ai-gateway'] }
  let(:grpc_route) { template['GRPCRoute/test-ai-gateway'] }

  def expect_rendered(template)
    expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
  end

  context 'when ai-gateway.install is false (default)' do
    let(:values) { default_values }

    it 'does not add AI Gateway listeners to the Gateway', :aggregate_failures do
      expect_rendered(template)
      expect(gateway).not_to be_nil
      expect(listeners).not_to have_key('ai-gateway-web')
      expect(listeners).not_to have_key('ai-gateway-grpc')
    end
  end

  context 'when ai-gateway.install is true' do
    it 'adds the AI Gateway listeners next to the other components, once each', :aggregate_failures do
      expect_rendered(template)
      expect(web_listener).to include(
        'name' => 'ai-gateway-web',
        'protocol' => 'HTTPS',
        'port' => 443,
        'hostname' => 'ai-gateway.example.com',
        'allowedRoutes' => { 'namespaces' => { 'from' => 'Same' } },
        'tls' => {
          'mode' => 'Terminate',
          'certificateRefs' => [{ 'name' => 'ai-gateway-tls' }]
        }
      )
      expect(grpc_listener).to include(
        'name' => 'ai-gateway-grpc',
        'protocol' => 'HTTPS',
        'port' => 443,
        'hostname' => 'grpc-ai-gateway.example.com',
        'allowedRoutes' => { 'namespaces' => { 'from' => 'Same' } },
        'tls' => {
          'mode' => 'Terminate',
          'certificateRefs' => [{ 'name' => 'ai-gateway-grpc-tls' }]
        }
      )
      expect(listeners.keys).to include('gitlab-web', 'registry-web', 'kas-web', 'gitlab-ssh')
      names = gateway['spec']['listeners'].map { |listener| listener['name'] }
      expect(names).to eq(names.uniq)

      # Route sectionName defaults come from the ai-gateway subchart. If they drift from the
      # listener names above, the routes silently detach from the Gateway.
      expect(web_route['spec']['parentRefs'][0]).to include('name' => 'test-gw', 'sectionName' => 'ai-gateway-web')
      expect(grpc_route['spec']['parentRefs'][0]).to include('name' => 'test-gw', 'sectionName' => 'ai-gateway-grpc')
      expect(web_route['spec']['hostnames']).to eq([web_listener['hostname']])
      expect(grpc_route['spec']['hostnames']).to eq([grpc_listener['hostname']])
    end

    context 'with global.hosts.domain set' do
      let(:values) do
        super().deep_merge(YAML.safe_load(%(
          global:
            hosts:
              domain: apps.example.org
        )))
      end

      it 'derives both hostnames from the domain', :aggregate_failures do
        expect_rendered(template)
        expect(web_listener['hostname']).to eq('ai-gateway.apps.example.org')
        expect(grpc_listener['hostname']).to eq('grpc-ai-gateway.apps.example.org')
        expect(web_route['spec']['hostnames']).to eq(['ai-gateway.apps.example.org'])
        expect(grpc_route['spec']['hostnames']).to eq(['grpc-ai-gateway.apps.example.org'])
      end
    end

    context 'with global.hosts.hostSuffix set' do
      let(:values) do
        super().deep_merge(YAML.safe_load(%(
          global:
            hosts:
              hostSuffix: beta
        )))
      end

      it 'applies the suffix to the AI Gateway hostname before prefixing the gRPC one', :aggregate_failures do
        expect_rendered(template)
        expect(web_listener['hostname']).to eq('ai-gateway-beta.example.com')
        expect(grpc_listener['hostname']).to eq('grpc-ai-gateway-beta.example.com')
        expect(web_route['spec']['hostnames']).to eq(['ai-gateway-beta.example.com'])
        expect(grpc_route['spec']['hostnames']).to eq(['grpc-ai-gateway-beta.example.com'])
      end
    end

    context 'with global.hosts.aiGateway.name set' do
      let(:values) do
        super().deep_merge(YAML.safe_load(%(
          global:
            hosts:
              aiGateway:
                name: aigw.example.com
        )))
      end

      it 'uses the name for the web listener, and prefixes it for the gRPC listener', :aggregate_failures do
        expect_rendered(template)
        expect(web_listener['hostname']).to eq('aigw.example.com')
        expect(grpc_listener['hostname']).to eq('grpc-aigw.example.com')
        expect(web_route['spec']['hostnames']).to eq(['aigw.example.com'])
        expect(grpc_route['spec']['hostnames']).to eq(['grpc-aigw.example.com'])
      end
    end

    context 'with global.hosts.aiGateway.name and global.hosts.hostSuffix set' do
      let(:values) do
        super().deep_merge(YAML.safe_load(%(
          global:
            hosts:
              hostSuffix: beta
              aiGateway:
                name: aigw.example.com
        )))
      end

      it 'does not apply the suffix to the explicit name', :aggregate_failures do
        expect_rendered(template)
        expect(web_listener['hostname']).to eq('aigw.example.com')
        expect(grpc_listener['hostname']).to eq('grpc-aigw.example.com')
        expect(web_route['spec']['hostnames']).to eq(['aigw.example.com'])
        expect(grpc_route['spec']['hostnames']).to eq(['grpc-aigw.example.com'])
      end
    end

    context 'with listener certificateRefs overridden' do
      let(:values) do
        super().deep_merge(YAML.safe_load(%(
          gatewayApiResources:
            gateway:
              listeners:
                ai-gateway-web:
                  tls:
                    certificateRefs:
                      - name: custom-aigw-tls
                ai-gateway-grpc:
                  tls:
                    certificateRefs:
                      - name: custom-aigw-grpc-tls
        )))
      end

      it 'uses the overridden certificates and keeps the TLS mode', :aggregate_failures do
        expect_rendered(template)
        expect(web_listener['tls']).to eq('mode' => 'Terminate', 'certificateRefs' => [{ 'name' => 'custom-aigw-tls' }])
        expect(grpc_listener['tls']).to eq('mode' => 'Terminate', 'certificateRefs' => [{ 'name' => 'custom-aigw-grpc-tls' }])
      end
    end
  end
end
