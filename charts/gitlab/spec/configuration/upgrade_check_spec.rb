# frozen_string_literal: true

require 'spec_helper'
require 'helm_template_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'

describe 'upgrade check hook' do
  let(:template) { HelmTemplate.new(HelmTemplate.defaults) }
  let(:raw_runcheck) { template.dig('ConfigMap/test-gitlab-upgrade-check', 'data', 'runcheck') }

  let(:stop) { raw_runcheck[/^MIN_VERSION=(\d+\.\d+)$/, 1] }
  let(:chart_stop) { raw_runcheck[/^CHART_MIN_VERSION=(\d+\.\d+)$/, 1] }

  let(:docs_link_lines) do
    [
      'Please follow the upgrade documentation at https://docs.gitlab.com/charts/releases/8_0/',
      "and upgrade to GitLab Helm Chart version #{chart_stop}.x before upgrading to #{chart_after_stop}."
    ]
  end

  def split(version)
    version.split('.').first(2).map(&:to_i)
  end

  def below(version)
    major, minor = split(version)
    minor.zero? ? "#{major - 1}.11.0" : "#{major}.#{minor - 1}.0"
  end

  def above(version)
    major, minor = split(version)
    "#{major}.#{minor + 1}.0"
  end

  def numerically_above(version)
    major, minor = split(version)
    "#{major}.#{10**minor.to_s.length}.0"
  end

  def previous_major(version)
    "#{split(version).first - 1}.11.0"
  end

  def after_stop
    above(stop)
  end

  def chart_after_stop
    above(chart_stop)
  end

  def refused_lines(old_chart, old_gitlab, new_chart, new_gitlab)
    [
      "It seems you are upgrading the GitLab Helm Chart from #{old_chart} (GitLab #{old_gitlab}) to #{new_chart} (GitLab #{new_gitlab}).",
      "It is required to upgrade to the latest #{chart_stop}.x version first before proceeding."
    ]
  end

  def runcheck(gitlab_version:, chart_version:, chart_info: nil)
    Dir.mktmpdir do |tmpdir|
      chart_info_dir = File.join(tmpdir, 'chart-info')
      termination_log = File.join(tmpdir, 'termination-log')
      script = File.join(tmpdir, 'runcheck')

      if chart_info
        FileUtils.mkdir_p(chart_info_dir)
        chart_info.each { |key, value| File.write(File.join(chart_info_dir, key), value) }
      end

      File.write(script, raw_runcheck
        .gsub('/chart-info/', "#{chart_info_dir}/")
        .gsub('/dev/termination-log', termination_log))

      stdout, stderr, status = Open3.capture3(
        'env', '-i', 'PATH=/nonexistent',
        "GITLAB_VERSION=#{gitlab_version}", "CHART_VERSION=#{chart_version}",
        '/bin/sh', script
      )

      termination = File.exist?(termination_log) ? File.read(termination_log) : ''

      { exit_code: status.exitstatus, stdout: stdout, stderr: stderr, termination: termination }
    end
  end

  def outcome(exit_code, lines)
    {
      exit_code: exit_code,
      stdout: lines.map { |line| "#{line}\n" }.join,
      stderr: '',
      termination: lines.map { |line| "#{line} " }.join
    }
  end

  def passed
    outcome(0, [])
  end

  def refused(lines)
    outcome(1, lines)
  end

  it 'renders the script with the upgrade stops' do
    expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
    expect(stop).to match(/\A\d+\.\d+\z/)
    expect(chart_stop).to match(/\A\d+\.\d+\z/)
  end

  it 'refuses an upgrade from below the upgrade stop' do
    old_gitlab = below(stop)
    old_chart = below(chart_stop)

    result = runcheck(
      gitlab_version: "v#{after_stop}", chart_version: chart_after_stop,
      chart_info: { 'gitlabVersion' => "v#{old_gitlab}", 'gitlabChartVersion' => old_chart }
    )

    expect(result).to eq(refused(refused_lines(old_chart, old_gitlab, chart_after_stop, after_stop)))
  end

  it 'allows an upgrade from the upgrade stop' do
    result = runcheck(
      gitlab_version: "v#{after_stop}", chart_version: chart_after_stop,
      chart_info: { 'gitlabVersion' => "v#{stop}.0", 'gitlabChartVersion' => "#{chart_stop}.0" }
    )

    expect(result).to eq(passed)
  end

  it 'compares minor versions numerically' do
    result = runcheck(
      gitlab_version: "v#{above(numerically_above(stop))}", chart_version: above(numerically_above(chart_stop)),
      chart_info: { 'gitlabVersion' => "v#{numerically_above(stop)}", 'gitlabChartVersion' => numerically_above(chart_stop) }
    )

    expect(result).to eq(passed)
  end

  it 'links the upgrade documentation on a major version jump' do
    old_gitlab = previous_major(stop)
    old_chart = previous_major(chart_stop)

    result = runcheck(
      gitlab_version: "v#{after_stop}", chart_version: chart_after_stop,
      chart_info: { 'gitlabVersion' => "v#{old_gitlab}", 'gitlabChartVersion' => old_chart }
    )

    expect(result).to eq(refused(refused_lines(old_chart, old_gitlab, chart_after_stop, after_stop) + docs_link_lines))
  end

  it 'skips the check when the new version is not semver' do
    result = runcheck(
      gitlab_version: 'master', chart_version: chart_after_stop,
      chart_info: { 'gitlabVersion' => "v#{below(stop)}", 'gitlabChartVersion' => below(chart_stop) }
    )

    expect(result).to eq(passed)
  end

  it 'skips the check when the old version is not semver' do
    result = runcheck(
      gitlab_version: "v#{after_stop}", chart_version: chart_after_stop,
      chart_info: { 'gitlabVersion' => 'master', 'gitlabChartVersion' => below(chart_stop) }
    )

    expect(result).to eq(passed)
  end

  it 'skips the check when the old version is empty' do
    result = runcheck(
      gitlab_version: "v#{after_stop}", chart_version: chart_after_stop,
      chart_info: { 'gitlabVersion' => '', 'gitlabChartVersion' => below(chart_stop) }
    )

    expect(result).to eq(passed)
  end

  it 'refuses an upgrade without chart-info' do
    result = runcheck(gitlab_version: "v#{after_stop}", chart_version: chart_after_stop)

    expect(result).to eq(refused([
      'It seems you are attempting an unsupported upgrade path.',
      'Please follow the upgrade documentation at https://docs.gitlab.com/update/upgrade_paths/'
    ]))
  end

  context 'with -ee version suffixes' do
    it 'allows an upgrade from the upgrade stop' do
      result = runcheck(
        gitlab_version: "v#{after_stop}-ee", chart_version: chart_after_stop,
        chart_info: { 'gitlabVersion' => "v#{stop}.3-ee", 'gitlabChartVersion' => "#{chart_stop}.3" }
      )

      expect(result).to eq(passed)
    end

    it 'refuses an upgrade from below the upgrade stop' do
      old_gitlab = "#{below(stop)}-ee"
      old_chart = below(chart_stop)

      result = runcheck(
        gitlab_version: "v#{after_stop}-ee", chart_version: chart_after_stop,
        chart_info: { 'gitlabVersion' => "v#{old_gitlab}", 'gitlabChartVersion' => old_chart }
      )

      expect(result).to eq(refused(refused_lines(old_chart, old_gitlab, chart_after_stop, "#{after_stop}-ee")))
    end
  end
end
