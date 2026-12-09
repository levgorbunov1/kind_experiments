# frozen_string_literal: true

require 'spec_helper'
require 'hash_deep_merge'
require 'helm_template_helper'
require 'yaml'

describe 'Org Mover configuration' do
  let(:default_values) { HelmTemplate.defaults }
  let(:webservice_deployment) { 'Deployment/test-webservice-default' }
  let(:other_rails_charts) { %w[migrations sidekiq toolbox] }
  let(:public_keys) { [] }
  let(:extra_values) { {} }
  let(:helm_template) do
    HelmTemplate.new(default_values.deep_merge(
      'global' => { 'appConfig' => { 'orgMover' => { 'publicKeys' => public_keys } } }
    ).deep_merge(extra_values))
  end

  def gitlab_yml(chart)
    YAML.safe_load(
      helm_template.dig("ConfigMap/test-#{chart}", 'data', 'gitlab.yml.erb')
    )['production']
  end

  def pod_spec(template, item)
    template.dig(item, 'spec', 'template', 'spec') ||
      template.dig(item, 'spec', 'jobTemplate', 'spec', 'template', 'spec')
  end

  def org_mover_secrets(sources)
    (sources || [])
      .filter_map { |source| source['secret'] }
      .select { |secret| (secret['items'] || []).any? { |i| i['path'].start_with?('org-mover/') } }
  end

  # Org Mover secrets projected into any volume of the pod.
  def org_mover_sources(template, item)
    org_mover_secrets(
      (pod_spec(template, item)['volumes'] || []).flat_map { |volume| volume.dig('projected', 'sources') || [] }
    )
  end

  def webservice_org_mover_sources(template, item)
    org_mover_secrets(template.projected_volume_sources(item, 'webservice-secrets'))
  end

  # Mounts of any container in the pod that reference Org Mover paths.
  def org_mover_mounts(template, item)
    spec = pod_spec(template, item)
    ((spec['containers'] || []) + (spec['initContainers'] || []))
      .flat_map { |container| container['volumeMounts'] || [] }
      .select { |mount| mount['mountPath'].include?('org-mover') || mount['subPath'].to_s.include?('org-mover') }
  end

  # The keys are read from the secrets volume mounted at /etc/gitlab.
  def webservice_secrets_mount(template, item)
    template.find_container(item, 'webservice')['volumeMounts']
      .find { |mount| mount['name'] == 'webservice-secrets' && mount['mountPath'] == '/etc/gitlab' }
  end

  def pod_resources(template)
    template.resources_by_kind('Deployment')
      .merge(template.resources_by_kind('StatefulSet'))
      .merge(template.resources_by_kind('Job'))
      .merge(template.resources_by_kind('CronJob'))
      .keys
  end

  context 'with default values' do
    it 'renders no org_mover section and mounts nothing' do
      expect(helm_template.exit_code).to eq(0), helm_template.stderr

      (other_rails_charts + ['webservice']).each do |chart|
        expect(gitlab_yml(chart)).not_to have_key('org_mover')
      end

      pod_resources(helm_template).each do |item|
        expect(org_mover_sources(helm_template, item)).to be_empty
      end
    end
  end

  context 'with one public key' do
    let(:public_keys) { [{ 'secret' => 'org-mover-key-a' }] }

    it 'renders the path and projects the key with the default key name into /etc/gitlab' do
      expect(helm_template.exit_code).to eq(0), helm_template.stderr

      expect(gitlab_yml('webservice')['org_mover']).to eq(
        'public_key_files' => ['/etc/gitlab/org-mover/0.pem']
      )

      expect(webservice_org_mover_sources(helm_template, webservice_deployment)).to eq([
        { 'name' => 'org-mover-key-a', 'items' => [{ 'key' => 'public.pem', 'path' => 'org-mover/0.pem' }] }
      ])

      expect(webservice_secrets_mount(helm_template, webservice_deployment)).to include('readOnly' => true)
      expect(org_mover_mounts(helm_template, webservice_deployment)).to be_empty
    end

    it 'changes the webservice config checksum annotation' do
      default_template = HelmTemplate.new(default_values)

      checksum = ->(t) { t.template_annotations(webservice_deployment)['checksum/config'] }

      expect(checksum.call(helm_template)).not_to eq(checksum.call(default_template))
    end

    it 'does not configure or mount the key in other pods' do
      expect(helm_template.exit_code).to eq(0), helm_template.stderr

      other_rails_charts.each do |chart|
        expect(gitlab_yml(chart)).not_to have_key('org_mover')
      end

      (pod_resources(helm_template) - [webservice_deployment]).each do |item|
        expect(org_mover_sources(helm_template, item)).to be_empty, "#{item} projects Org Mover keys"
        expect(org_mover_mounts(helm_template, item)).to be_empty, "#{item} mounts Org Mover keys"
      end
    end
  end

  context 'with two public keys' do
    let(:public_keys) do
      [
        { 'secret' => 'org-mover-key-a' },
        { 'secret' => 'org-mover-key-b', 'key' => 'next.pem' }
      ]
    end

    it 'renders and projects each key at its own path' do
      expect(helm_template.exit_code).to eq(0), helm_template.stderr

      expect(gitlab_yml('webservice').dig('org_mover', 'public_key_files')).to eq(
        ['/etc/gitlab/org-mover/0.pem', '/etc/gitlab/org-mover/1.pem']
      )

      expect(webservice_org_mover_sources(helm_template, webservice_deployment)).to eq([
        { 'name' => 'org-mover-key-a', 'items' => [{ 'key' => 'public.pem', 'path' => 'org-mover/0.pem' }] },
        { 'name' => 'org-mover-key-b', 'items' => [{ 'key' => 'next.pem', 'path' => 'org-mover/1.pem' }] }
      ])
    end
  end

  context 'with multiple webservice deployments' do
    let(:public_keys) { [{ 'secret' => 'org-mover-key-a' }] }
    let(:extra_values) do
      {
        'gitlab' => {
          'webservice' => {
            'deployments' => {
              'default' => { 'ingress' => { 'path' => '/' } },
              'api' => { 'ingress' => { 'path' => '/api' } }
            }
          }
        }
      }
    end

    it 'projects the key into each webservice Deployment' do
      expect(helm_template.exit_code).to eq(0), helm_template.stderr

      %w[Deployment/test-webservice-default Deployment/test-webservice-api].each do |item|
        expect(webservice_org_mover_sources(helm_template, item)).to eq([
          { 'name' => 'org-mover-key-a', 'items' => [{ 'key' => 'public.pem', 'path' => 'org-mover/0.pem' }] }
        ]), "#{item} does not project the Org Mover key"
      end
    end
  end

  context 'when a public key entry has no secret' do
    let(:public_keys) { [{ 'key' => 'public.pem' }] }

    it 'fails to render' do
      expect(helm_template.exit_code).not_to eq(0)
      expect(helm_template.stderr).to include('global.appConfig.orgMover.publicKeys[0].secret is required')
    end
  end
end
