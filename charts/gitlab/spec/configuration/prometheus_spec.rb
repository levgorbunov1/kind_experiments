require 'spec_helper'
require 'helm_template_helper'
require 'yaml'

describe 'Prometheus configuration' do
  let(:pvc) { 'PersistentVolumeClaim/test-prometheus-server' }

  context 'with default values' do
    let(:template) { HelmTemplate.new(HelmTemplate.defaults) }

    it 'keeps the server PVC when the subchart is removed' do
      expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
      expect(template.dig(pvc, 'metadata', 'annotations')).to include('helm.sh/resource-policy' => 'keep')
    end
  end

  context 'with additional PVC annotations' do
    let(:template) do
      HelmTemplate.new(HelmTemplate.with_defaults(%(
        prometheus:
          server:
            persistentVolume:
              annotations:
                example.com/owner: monitoring
      )))
    end

    it 'merges them with the keep policy' do
      expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
      expect(template.dig(pvc, 'metadata', 'annotations')).to include(
        'helm.sh/resource-policy' => 'keep',
        'example.com/owner' => 'monitoring'
      )
    end
  end

  context 'when the keep policy is overridden' do
    let(:template) do
      HelmTemplate.new(HelmTemplate.with_defaults(%(
        prometheus:
          server:
            persistentVolume:
              annotations:
                helm.sh/resource-policy: ""
      )))
    end

    it 'lets Helm delete the PVC' do
      expect(template.exit_code).to eq(0), "Unexpected error code #{template.exit_code} -- #{template.stderr}"
      expect(template.dig(pvc, 'metadata', 'annotations')).to include('helm.sh/resource-policy' => '')
    end
  end
end
