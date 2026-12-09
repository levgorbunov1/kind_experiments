require 'spec_helper'
require 'helm_template_helper'
require 'yaml'
require 'hash_deep_merge'

describe 'Workhorse alternate assets configuration' do
  let(:default_values) { HelmTemplate.defaults }
  let(:values) { default_values }
  let(:template) { HelmTemplate.new(values) }
  let(:deployment) { 'Deployment/test-webservice-default' }
  let(:raw_toml) { template.dig('ConfigMap/test-workhorse-default', 'data', 'workhorse-config.toml.tpl') }
  let(:alt_volume) { template.find_volume(deployment, 'workhorse-alt-assets') }
  let(:copy_container) { template.find_container(deployment, 'copy-alt-assets', true) }

  def alt_assets_values(alt_assets, global: {})
    YAML.safe_load(%(
      global: #{global.to_json}
      gitlab:
        webservice:
          workhorse:
            altAssets: #{alt_assets.to_json}
    )).deep_merge(default_values)
  end

  context 'with default values' do
    it 'does not configure alternate assets' do
      expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
      expect(raw_toml).not_to include('alt_document_root')
      expect(alt_volume).to be_nil
      expect(copy_container).to be_nil
      expect(template.find_volume_mount(deployment, 'gitlab-workhorse', 'workhorse-alt-assets')).to be_nil
    end
  end

  context 'when enabled in copy mode' do
    let(:values) { alt_assets_values({ 'enabled' => true, 'version' => '19.3.3' }) }

    it 'copies the assets of the other version and serves them from Workhorse only', :aggregate_failures do
      expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
      expect(raw_toml).to include('alt_document_root = "/srv/gitlab/alt-public"')

      expect(alt_volume).to eq({ 'name' => 'workhorse-alt-assets', 'emptyDir' => {} })
      expect(copy_container['image']).to eq('registry.gitlab.com/gitlab-org/build/cng/gitlab-workhorse-ee:v19.3.3')
      expect(copy_container['command']).to eq(['cp', '-R', '/srv/gitlab/public/assets', '/srv/gitlab/alt-public/'])
      expect(copy_container['volumeMounts']).to eq([{ 'name' => 'workhorse-alt-assets', 'mountPath' => '/srv/gitlab/alt-public' }])

      expect(template.find_volume_mount(deployment, 'gitlab-workhorse', 'workhorse-alt-assets')).to eq(
        'name' => 'workhorse-alt-assets', 'mountPath' => '/srv/gitlab/alt-public', 'readOnly' => true
      )
      expect(template.find_volume_mount(deployment, 'webservice', 'workhorse-alt-assets')).to be_nil
    end
  end

  context 'when enabled in imageVolume mode' do
    let(:values) do
      alt_assets_values({ 'enabled' => true, 'version' => '19.3.3', 'mode' => 'imageVolume' },
        global: { 'image' => { 'tagSuffix' => '-fips' } })
    end

    it 'mounts the Workhorse image of the other version' do
      expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
      expect(raw_toml).to include('alt_document_root = "/srv/gitlab/alt-public"')
      expect(copy_container).to be_nil
      expect(alt_volume).to eq(
        'name' => 'workhorse-alt-assets',
        'image' => {
          'reference' => 'registry.gitlab.com/gitlab-org/build/cng/gitlab-workhorse-ee:v19.3.3-fips',
          'pullPolicy' => 'IfNotPresent'
        }
      )
      expect(template.find_volume_mount(deployment, 'gitlab-workhorse', 'workhorse-alt-assets')).to eq(
        'name' => 'workhorse-alt-assets',
        'mountPath' => '/srv/gitlab/alt-public/assets',
        'subPath' => 'srv/gitlab/public/assets',
        'readOnly' => true
      )
    end

    context 'with a custom image' do
      let(:values) do
        alt_assets_values({
          'enabled' => true,
          'mode' => 'imageVolume',
          'image' => { 'repository' => 'mirror.example.com/workhorse', 'tag' => 'custom', 'pullPolicy' => 'Always' }
        })
      end

      it 'uses the custom image without a version' do
        expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
        expect(alt_volume['image']).to eq('reference' => 'mirror.example.com/workhorse:custom', 'pullPolicy' => 'Always')
      end
    end
  end

  context 'when enabled for a single deployment' do
    let(:values) do
      YAML.safe_load(%(
        gitlab:
          webservice:
            deployments:
              default:
                ingress:
                  path: /
              api:
                ingress:
                  path: /api
                workhorse:
                  altAssets:
                    enabled: true
                    version: 19.3.3
      )).deep_merge(default_values)
    end

    it 'only configures that deployment' do
      expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
      expect(template.find_volume('Deployment/test-webservice-api', 'workhorse-alt-assets')).not_to be_nil
      expect(template.dig('ConfigMap/test-workhorse-api', 'data', 'workhorse-config.toml.tpl')).to include('alt_document_root')
      expect(alt_volume).to be_nil
      expect(raw_toml).not_to include('alt_document_root')
    end
  end

  context 'with invalid values' do
    let(:values) { alt_assets_values({ 'enabled' => true, 'mode' => 'foo' }) }

    it 'fails the schema validation' do
      expect(template.exit_code).not_to eq(0)
      expect(template.stderr).to include("at '/workhorse/altAssets/mode': value must be one of 'copy', 'imageVolume'")
    end

    context 'for a single deployment' do
      let(:values) do
        alt_assets_values({ 'enabled' => true }).deep_merge(YAML.safe_load(%(
          gitlab:
            webservice:
              deployments:
                default:
                  workhorse:
                    altAssets:
                      mode: foo
        )))
      end

      it 'fails to render' do
        expect(template.exit_code).not_to eq(0)
        expect(template.stderr).to include('`mode` must be either `copy` or `imageVolume`, got `foo`')
        expect(template.stderr).to include('`version` must be set to the GitLab version whose assets are served')
      end
    end
  end
end
