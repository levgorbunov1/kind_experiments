# frozen_string_literal: true

require 'spec_helper'
require 'helm_template_helper'
require 'yaml'
require 'hash_deep_merge'

describe 'Service Ping configuration' do
  let(:default_secret_name) { 'test-gitlab-service-ping-secret' }
  let(:secret_path) { 'service_ping/.gitlab_service_ping_secret' }
  let(:secret_file) { '/etc/gitlab/service_ping/.gitlab_service_ping_secret' }

  # Every Rails process runs the initializer that reads the key, so it is mounted on
  # sidekiq and toolbox as well as webservice, like the Workhorse secret, and each
  # projects it into /etc/gitlab directly.
  let(:rails_mounts) do
    {
      'test-webservice' => ['Deployment/test-webservice-default', 'webservice-secrets'],
      'test-sidekiq' => ['Deployment/test-sidekiq-all-in-1-v2', 'sidekiq-secrets'],
      'test-toolbox' => ['Deployment/test-toolbox', 'toolbox-secrets']
    }
  end

  def gitlab_yml(template, config_map)
    YAML.safe_load(template.dig("ConfigMap/#{config_map}", 'data', 'gitlab.yml.erb'))
  end

  def generate_secrets_script(template)
    template.dig('ConfigMap/test-shared-secrets', 'data', 'generate-secrets')
  end

  def declared_secrets(template)
    template.resources_by_kind('GitLabSecrets').values.first.dig('spec', 'secrets')
  end

  # Every Rails deployment mounts `secret_name`/`key` at the path Rails reads, and
  # gitlab.yml points there. The mount is optional, so a missing Secret does not
  # block the pods from starting.
  def expect_rails_mounts(template, secret_name, key)
    rails_mounts.each do |config_map, (deployment, volume)|
      expect(gitlab_yml(template, config_map)['production']['service_ping'])
        .to eq('secret_file' => secret_file)

      secret = template.get_projected_secret(deployment, volume, secret_name)
      expect(secret).not_to be_nil, "#{deployment} does not mount #{secret_name}"
      expect(secret['items']).to eq([{ 'key' => key, 'path' => secret_path }])
      expect(secret['optional']).to be(true), "#{deployment} requires #{secret_name}"
    end
  end

  context 'by default' do
    let(:template) { HelmTemplate.new(HelmTemplate.with_defaults({})) }

    it 'generates the secret and mounts it on every Rails deployment', :aggregate_failures do
      expect(template.exit_code).to eq(0), template.stderr

      script = generate_secrets_script(template)
      expect(script).to include(default_secret_name)
      expect(script).to include('--from-literal=secret=$(gen_random_base64 32)')

      expect_rails_mounts(template, default_secret_name, 'secret')
    end
  end

  context 'with shared-secrets.provider controller' do
    let(:template) do
      HelmTemplate.new(HelmTemplate.with_defaults(%(
        shared-secrets:
          provider: controller
      )))
    end

    it 'declares the secret in the GitLabSecrets resource', :aggregate_failures do
      expect(template.exit_code).to eq(0), template.stderr

      entry = declared_secrets(template).find { |s| s['name'] == default_secret_name }
      expect(entry).not_to be_nil
      # The same recipe the job backend runs: 32 random bytes, standard base64.
      expect(entry['generators']).to eq([
        { 'type' => 'bytes', 'key' => 'secret', 'length' => 32, 'encoding' => 'base64' }
      ])
    end
  end

  context 'with shared-secrets disabled' do
    let(:template) do
      HelmTemplate.new(HelmTemplate.with_defaults(%(
        shared-secrets:
          enabled: false
      )))
    end

    # Nothing generates the Secret. The optional mount lets the pods start without it.
    it 'still mounts the default secret, optionally, on every Rails deployment', :aggregate_failures do
      expect(template.exit_code).to eq(0), template.stderr

      expect(template.resources_by_kind('ConfigMap')['ConfigMap/test-shared-secrets']).to be_nil
      expect_rails_mounts(template, default_secret_name, 'secret')
    end
  end

  context 'when jwtSecret names a user-provided secret' do
    let(:secret_name) { 'my-service-ping-secret' }

    let(:values) do
      HelmTemplate.with_defaults(%(
        global:
          appConfig:
            servicePing:
              jwtSecret:
                secret: #{secret_name}
                key: test-key
      ))
    end

    it 'generates into and mounts that secret and key instead of the default', :aggregate_failures do
      template = HelmTemplate.new(values)
      expect(template.exit_code).to eq(0), template.stderr

      expect(generate_secrets_script(template)).to include(secret_name)
      expect(generate_secrets_script(template)).not_to include(default_secret_name)

      expect_rails_mounts(template, secret_name, 'test-key')
    end

    it 'is what the GitLabSecrets resource names too', :aggregate_failures do
      template = HelmTemplate.new(values.deep_merge(YAML.safe_load(%(
        shared-secrets:
          provider: controller
      ))))
      expect(template.exit_code).to eq(0), template.stderr

      names = declared_secrets(template).map { |s| s['name'] }
      expect(names).to include(secret_name)
      expect(names).not_to include(default_secret_name)
    end
  end

  context 'when jwtSecret.key is empty' do
    let(:template) do
      HelmTemplate.new(HelmTemplate.with_defaults(%(
        global:
          appConfig:
            servicePing:
              jwtSecret:
                secret: my-service-ping-secret
                key: ""
      )))
    end

    it 'defaults the key to secret on every Rails deployment', :aggregate_failures do
      expect(template.exit_code).to eq(0), template.stderr

      expect_rails_mounts(template, 'my-service-ping-secret', 'secret')
    end
  end
end
