# frozen_string_literal: true

require 'spec_helper'
require 'helm_template_helper'
require 'yaml'
require 'hash_deep_merge'

describe 'ServiceAccount token mounting' do
  # PLEASE UPDATE AS NEW COMPONENTS ARE ADDED (unless they are enabled by default)
  let(:all_workloads_values) do
    HelmTemplate.with_defaults(%(
      global:
        ingress:
          configureCertmanager: false
        gatewayApi:
          installEnvoy: false
        kas:
          enabled: true
        pages:
          enabled: true
        praefect:
          enabled: true
      gitlab:
        toolbox:
          backups:
            cron:
              enabled: true
          databaseReindex:
            cron:
              enabled: true
      registry:
        database:
          enabled: true
          migrations:
            enabled: true
    ))
  end

  # Third-party subcharts, plus the Jobs that call the Kubernetes API and so need the token
  let(:ignored_workloads) do
    %r{\A(Deployment|Job|StatefulSet|CronJob)/test-(certmanager|gitlab-runner|prometheus|postgresql|redis|nginx-ingress|minio|envoy|issuer|shared-secrets)}
  end

  # CronJobs set the field only when their own key is set. See the 11.0 upgrade notes.
  let(:opt_in_cron_jobs) { %w[CronJob/test-toolbox-backup CronJob/test-toolbox-db-reindex] }

  def pod_spec(template, name)
    path = name.start_with?('CronJob/') ? %w[spec jobTemplate spec template spec] : %w[spec template spec]
    template.dig(name, *path)
  end

  def workloads(template)
    %w[Deployment StatefulSet Job CronJob].flat_map { |kind| template.resources_by_kind(kind).keys }
      .reject { |name| ignored_workloads.match?(name) }
  end

  def render(extra = {})
    template = HelmTemplate.new(all_workloads_values.deep_merge(extra))
    expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
    template
  end

  context 'by default' do
    it 'covers every workload and sets the field everywhere except the opt-in CronJobs' do
      template = render
      names = workloads(template)

      expect(names).to include(
        'StatefulSet/test-praefect',
        'Job/test-gitlab-upgrade-check',
        *opt_in_cron_jobs
      )
      expect(names.grep(%r{\AJob/test-registry-migrations})).not_to be_empty

      (names - opt_in_cron_jobs).each do |name|
        expect(pod_spec(template, name)).to include('automountServiceAccountToken' => false), name
      end

      opt_in_cron_jobs.each do |name|
        expect(pod_spec(template, name)).not_to have_key('automountServiceAccountToken'), name
      end
    end
  end

  context 'when global.serviceAccount.automountServiceAccountToken is true' do
    it 'sets the field to true everywhere except the opt-in CronJobs' do
      template = render('global' => { 'serviceAccount' => { 'automountServiceAccountToken' => true } })

      (workloads(template) - opt_in_cron_jobs).each do |name|
        expect(pod_spec(template, name)).to include('automountServiceAccountToken' => true), name
      end

      opt_in_cron_jobs.each do |name|
        expect(pod_spec(template, name)).not_to have_key('automountServiceAccountToken'), name
      end
    end
  end

  context 'when a toolbox CronJob key is set' do
    [true, false].each do |value|
      it "sets automountServiceAccountToken to #{value} on the backup CronJob only" do
        template = render('gitlab' => { 'toolbox' => { 'backups' => { 'cron' => { 'automountServiceAccountToken' => value } } } })

        expect(pod_spec(template, 'CronJob/test-toolbox-backup')).to include('automountServiceAccountToken' => value)
        expect(pod_spec(template, 'CronJob/test-toolbox-db-reindex')).not_to have_key('automountServiceAccountToken')
      end

      it "sets automountServiceAccountToken to #{value} on the database reindex CronJob only" do
        template = render('gitlab' => { 'toolbox' => { 'databaseReindex' => { 'cron' => { 'automountServiceAccountToken' => value } } } })

        expect(pod_spec(template, 'CronJob/test-toolbox-db-reindex')).to include('automountServiceAccountToken' => value)
        expect(pod_spec(template, 'CronJob/test-toolbox-backup')).not_to have_key('automountServiceAccountToken')
      end
    end
  end
end
