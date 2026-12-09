require 'spec_helper'
require 'check_config_helper'
require 'yaml'
require 'hash_deep_merge'

describe 'checkConfig postgresql' do
  describe 'database' do
    let(:success_values) { default_required_values }

    let(:error_values) do
      v = default_required_values.clone
      v["global"].delete("psql")
      v
    end

    let(:error_output) { 'You must configure a PostgreSQL connection.' }

    include_examples 'config validation',
                     success_description: 'when PostgreSQL is configured globally',
                     error_description: 'when PostgreSQL is not configured globally'
  end

  describe 'database with decomposed main' do
    let(:success_values) do
      v = default_required_values.clone
      v["global"]["psql"] = {
        "main" => {
          "host" => "psql-main.example.com",
          "password" => { "secret" => "psql-secret", "key" => "password" }
        }
      }
      v
    end

    include_examples 'config validation',
                     success_description: 'when only `global.psql.main` host and password are configured'
  end

  describe 'database.externaLoadBalancing' do
    let(:success_values) do
      YAML.safe_load(%(
        global:
          psql:
            host: primary
            password:
              secret: bar
            load_balancing:
              hosts: [a, b, c]
      )).deep_merge!(default_required_values)
    end

    let(:error_values) do
      YAML.safe_load(%(
        global:
          psql:
            host: primary
            password:
              secret: bar
            load_balancing:
              invalid: item
      )).deep_merge!(default_required_values)
    end

    let(:error_output) { 'You must specify `load_balancing.hosts` or `load_balancing.discover`' }

    include_examples 'config validation',
                     success_description: 'when database load balancing is configured per requirements',
                     error_description: 'when database load balancing is missing required elements'

    describe 'database.externaLoadBalancing.hosts' do
      let(:success_values) do
        YAML.safe_load(%(
          global:
            psql:
              host: primary
              password:
                secret: bar
              load_balancing:
                hosts: [a, b, c]
        )).deep_merge!(default_required_values)
      end

      let(:error_values) do
        YAML.safe_load(%(
          global:
            psql:
              host: primary
              password:
                secret: bar
              load_balancing:
                hosts: a
        )).deep_merge!(default_required_values)
      end

      let(:error_output) { 'Database load balancing using `hosts` is configured, but does not appear to be a list' }

      include_examples 'config validation',
                       success_description: 'when database load balancing is configured for hosts, with an array',
                       error_description: 'when database load balancing is configured for hosts, without an array'
    end

    describe 'database.externaLoadBalancing.discover' do
      let(:success_values) do
        YAML.safe_load(%(
          global:
            psql:
              host: primary
              password:
                secret: bar
              load_balancing:
                discover:
                  record: secondary
        )).deep_merge!(default_required_values)
      end

      let(:error_values) do
        YAML.safe_load(%(
          global:
            psql:
              host: primary
              password:
                secret: bar
              load_balancing:
                discover: true
        )).deep_merge!(default_required_values)
      end

      let(:error_output) { 'Database load balancing using `discover` is configured, but does not appear to be a map' }

      include_examples 'config validation',
                       success_description: 'when database load balancing is configured for discover, with a map',
                       error_description: 'when database load balancing is configured for discover, without a map'
    end
  end

  describe 'PostgreSQL SSL without fsGroup warning' do
    # `helm template` doesn't render NOTES.txt, so render the release notes
    # with a client-side dry run.
    let(:notes) do
      stdout, stderr, status = Open3.capture3('helm install gitlab-checkconfig-test . --dry-run=client -f -',
                                              chdir: File.join(__dir__, '..', '..', '..'),
                                              stdin_data: YAML.dump(values))
      raise "helm install --dry-run failed: #{stderr}" unless status.success?

      stdout[/^NOTES:\n(.*)/m, 1]
    end

    let(:warning) { 'PostgreSQL SSL is configured, but these charts have no `securityContext.fsGroup`' }

    let(:ssl_values) do
      YAML.safe_load(%(
        global:
          psql:
            ssl:
              secret: psql-ssl
              serverCA: server-ca.pem
              clientCertificate: client-certificate.pem
              clientKey: client-key.pem
      )).deep_merge!(HelmTemplate.defaults)
    end

    let(:without_fs_group) do
      YAML.safe_load(%(
        gitlab:
          webservice:
            securityContext:
              fsGroup:
      ))
    end

    context 'when PostgreSQL SSL is configured and every chart has an fsGroup' do
      let(:values) { ssl_values }

      it 'does not warn' do
        expect(notes).not_to include(warning)
      end
    end

    context 'when PostgreSQL SSL is configured and a chart has no fsGroup' do
      let(:values) { ssl_values.deep_merge!(without_fs_group) }

      it 'names the chart' do
        expect(notes).to include("#{warning}: gitlab.webservice.")
      end
    end

    context 'when PostgreSQL SSL is configured and Toolbox has no fsGroup' do
      let(:values) do
        ssl_values.deep_merge!(YAML.safe_load(%(
          gitlab:
            toolbox:
              securityContext:
                fsGroup:
        )))
      end

      it 'names the chart' do
        expect(notes).to include("#{warning}: gitlab.toolbox.")
      end
    end

    context 'when PostgreSQL SSL is not configured and a chart has no fsGroup' do
      let(:values) { HelmTemplate.defaults.deep_merge!(without_fs_group) }

      it 'does not warn' do
        expect(notes).not_to include(warning)
      end
    end

    context 'when Geo PostgreSQL SSL is configured on a secondary and Geo Log Cursor has no fsGroup' do
      let(:values) do
        YAML.safe_load(%(
          global:
            geo:
              enabled: true
              role: secondary
              psql:
                host: geo.db.example.com
                password:
                  secret: geo
                  key: postgresql-password
                ssl:
                  secret: geo-psql-ssl
                  serverCA: server-ca.pem
                  clientCertificate: client-certificate.pem
                  clientKey: client-key.pem
          gitlab:
            geo-logcursor:
              securityContext:
                fsGroup:
        )).deep_merge!(HelmTemplate.defaults)
      end

      it 'names the chart' do
        expect(notes).to include("#{warning}: gitlab.geo-logcursor.")
      end
    end
  end
end
