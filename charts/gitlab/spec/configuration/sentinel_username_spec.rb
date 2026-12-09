require 'spec_helper'
require 'helm_template_helper'
require 'runtime_template_helper'
require 'hash_deep_merge'
require 'tomlrb'
require 'yaml'

describe 'Sentinel username' do
  let(:rails_configmaps) { %w[test-webservice test-sidekiq test-toolbox] }
  let(:sentinel_auth) { { 'enabled' => true, 'secret' => 'sentinel-secret', 'key' => 'password', 'username' => 'sentinel' } }
  let(:sentinels) { [{ 'host' => 'sentinel.example.com', 'port' => 26379 }] }
  let(:values) do
    HelmTemplate.defaults.deep_merge(
      'global' => {
        'redis' => {
          'host' => 'redis.example.com',
          'sentinels' => sentinels,
          'sentinelAuth' => sentinel_auth
        },
        'appConfig' => {
          'incomingEmail' => {
            'enabled' => true,
            'address' => 'incoming+%{key}@example.com',
            'deliveryMethod' => 'sidekiq',
            'password' => { 'secret' => 'incoming-password' }
          },
          'serviceDeskEmail' => {
            'enabled' => true,
            'address' => 'service-desk+%{key}@example.com',
            'deliveryMethod' => 'sidekiq',
            'password' => { 'secret' => 'service-desk-password' }
          }
        }
      },
      'registry' => {
        'database' => { 'enabled' => true },
        'redis' => {
          'cache' => { 'enabled' => true },
          'rateLimiting' => { 'enabled' => true }
        }
      }
    )
  end

  let(:template) { HelmTemplate.new(values) }
  let(:files) do
    RuntimeTemplate.mock_files.merge(
      '/etc/gitlab/mailroom/password_incoming_email' => 'incoming-password',
      '/etc/gitlab/mailroom/password_service_desk' => 'service-desk-password'
    )
  end

  def rails_config(configmap)
    raw = template.dig("ConfigMap/#{configmap}", 'data', 'resque.yml.erb').dup
    YAML.safe_load(RuntimeTemplate.erb(raw_template: raw, files: files))['production']
  end

  def workhorse_config
    raw = template.dig('ConfigMap/test-workhorse-default', 'data', 'workhorse-config.toml.tpl').dup
    # Workhorse parses object_store as YAML, so drop the mocked token.
    workhorse_files = files.except('/etc/gitlab/objectstorage/object_store')
    Tomlrb.parse(RuntimeTemplate.gomplate(raw_template: raw, files: workhorse_files))['redis']
  end

  def exporter_config
    raw = template.dig('ConfigMap/test-gitlab-exporter', 'data', 'gitlab-exporter.yml.erb').dup
    YAML.safe_load(RuntimeTemplate.erb(raw_template: raw, files: files), aliases: true).dig('probes', 'sidekiq', 'opts')
  end

  def mailroom_options
    raw = template.dig('ConfigMap/test-mailroom', 'data', 'mail_room.yml').dup
    mailroom = YAML.safe_load(RuntimeTemplate.erb(raw_template: raw, files: files), permitted_classes: [Symbol])
    mailroom[:mailboxes].flat_map { |mailbox| mailbox.values_at(:delivery_options, :arbitration_options) }
  end

  def kas_sentinel_config
    YAML.safe_load(template.dig('ConfigMap/test-kas', 'data', 'config.yaml'), permitted_classes: [Symbol]).dig('redis', 'sentinel')
  end

  def registry_redis_config
    RuntimeTemplate.registry_config(template.dig('ConfigMap/test-registry', 'data', 'config.yml.tpl'))['redis']
  end

  context 'with Sentinels, Sentinel auth and a username' do
    it 'renders the username for every Sentinel consumer' do
      expect(template.exit_code).to eq(0), template.stderr

      rails_configmaps.each do |configmap|
        expect(rails_config(configmap)).to include('sentinel_username' => 'sentinel', 'sentinel_password' => RuntimeTemplate::JUNK_PASSWORD)
      end

      expect(workhorse_config).to include('SentinelUsername' => 'sentinel', 'SentinelPassword' => RuntimeTemplate::JUNK_PASSWORD)
      expect(exporter_config).to include('redis_sentinel_username' => 'sentinel')

      expect(mailroom_options.length).to eq(4)
      expect(mailroom_options).to all(include(sentinel_username: 'sentinel'))

      expect(kas_sentinel_config).to include('username' => 'sentinel')

      expect(registry_redis_config.dig('cache', 'sentinelusername')).to eq('sentinel')
      expect(registry_redis_config.dig('ratelimiter', 'sentinelusername')).to eq('sentinel')
    end
  end

  shared_examples 'renders no Sentinel username' do
    it 'omits the username for every Sentinel consumer' do
      expect(template.exit_code).to eq(0), template.stderr

      rails_configmaps.each do |configmap|
        expect(rails_config(configmap)).not_to have_key('sentinel_username')
      end

      expect(workhorse_config).not_to have_key('SentinelUsername')
      expect(exporter_config.to_h).not_to have_key('redis_sentinel_username')
      expect(mailroom_options).to all(satisfy { |options| !options.key?(:sentinel_username) })
      expect(kas_sentinel_config.to_h).not_to have_key('username')
      expect(registry_redis_config['cache']).not_to have_key('sentinelusername')
      expect(registry_redis_config['ratelimiter']).not_to have_key('sentinelusername')
    end
  end

  context 'with a username but Sentinel auth disabled' do
    let(:sentinel_auth) { { 'enabled' => false, 'username' => 'sentinel' } }

    it_behaves_like 'renders no Sentinel username'
  end

  context 'with Sentinel auth but no username' do
    let(:sentinel_auth) { { 'enabled' => true, 'secret' => 'sentinel-secret', 'key' => 'password' } }

    it_behaves_like 'renders no Sentinel username'
  end

  context 'with Sentinel auth and a username but no Sentinels' do
    let(:sentinels) { nil }

    it_behaves_like 'renders no Sentinel username'
  end
end
