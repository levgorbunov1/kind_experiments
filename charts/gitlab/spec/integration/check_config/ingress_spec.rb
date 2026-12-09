require 'spec_helper'
require 'check_config_helper'
require 'hash_deep_merge'

describe 'checkConfig ingress' do
  describe 'ingress.apiVersion' do
    # Pages is enabled wherever gitlab-pages values are set, because
    # gitlab.ingress.tls.configured fails on them while Pages is disabled.
    let(:success_values) do
      YAML.safe_load(%(
        global:
          ingress:
            apiVersion: networking.k8s.io/v1
          pages:
            enabled: true
        registry:
          ingress:
            apiVersion: networking.k8s.io/v1
        gitlab:
          kas:
            ingress:
              apiVersion: networking.k8s.io/v1
          gitlab-pages:
            ingress:
              apiVersion: networking.k8s.io/v1
          webservice:
            ingress:
              apiVersion: networking.k8s.io/v1
            extraIngress:
              apiVersion: networking.k8s.io/v1
            deployments:
              default:
                ingress:
                  path: /
                  apiVersion: networking.k8s.io/v1
      )).deep_merge!(default_required_values)
    end

    let(:error_values) do
      YAML.safe_load(%(
        global:
          ingress:
            apiVersion: networking.k8s.io/v1beta1
        registry:
          ingress:
            apiVersion: extensions/v1beta1
        gitlab:
          webservice:
            deployments:
              default:
                ingress:
                  path: /
                  apiVersion: networking.k8s.io/v1beta1
      )).deep_merge!(default_required_values)
    end

    let(:error_output) do
      'Remove or update the following settings: ' \
        '`gitlab.webservice.deployments.default.ingress.apiVersion: networking.k8s.io/v1beta1`, ' \
        '`global.ingress.apiVersion: networking.k8s.io/v1beta1`, ' \
        '`registry.ingress.apiVersion: extensions/v1beta1`'
    end

    include_examples 'config validation',
                     success_description: 'when every apiVersion is networking.k8s.io/v1',
                     error_description: 'when several legacy apiVersions are set'

    context 'when one legacy apiVersion is set' do
      include_context 'check config setup'
      using RSpec::Parameterized::TableSyntax

      where(:setting, :values_yaml) do
        'global.ingress.apiVersion'                                       | "global: {ingress: {apiVersion: networking.k8s.io/v1beta1}}"
        'global.ingress.apiVersion'                                       | "global: {ingress: {enabled: false, apiVersion: networking.k8s.io/v1beta1}}"
        'registry.ingress.apiVersion'                                     | "registry: {ingress: {apiVersion: networking.k8s.io/v1beta1}}"
        'gitlab.kas.ingress.apiVersion'                                   | "gitlab: {kas: {ingress: {apiVersion: networking.k8s.io/v1beta1}}}"
        'gitlab.gitlab-pages.ingress.apiVersion'                          | "{global: {pages: {enabled: true}}, gitlab: {gitlab-pages: {ingress: {apiVersion: networking.k8s.io/v1beta1}}}}"
        'gitlab.webservice.ingress.apiVersion'                            | "gitlab: {webservice: {ingress: {apiVersion: networking.k8s.io/v1beta1}}}"
        'gitlab.webservice.extraIngress.apiVersion'                       | "gitlab: {webservice: {extraIngress: {apiVersion: networking.k8s.io/v1beta1}}}"
        'gitlab.webservice.deployments.default.ingress.apiVersion'        | "gitlab: {webservice: {deployments: {default: {ingress: {path: /, apiVersion: networking.k8s.io/v1beta1}}}}}"
        'gitlab.webservice.deployments.default.extraIngress.apiVersion'   | "gitlab: {webservice: {deployments: {default: {ingress: {path: /}, extraIngress: {apiVersion: extensions/v1beta1}}}}}"
      end

      with_them do
        let(:values) { YAML.safe_load(values_yaml).deep_merge!(default_required_values) }

        it 'returns an error naming only that setting', :aggregate_failures do
          expect(exit_code).to be > 0
          expect(stderr).to include('Ingress objects support only: networking.k8s.io/v1.')
          expect(stderr).to include("`#{setting}: ")
          expect(stderr.scan(/`[\w.-]+\.apiVersion: /).length).to eq(1), stderr
        end
      end
    end
  end
end
