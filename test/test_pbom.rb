# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class TestPbom < Minitest::Test
  def test_that_it_has_a_version_number
    refute_nil ::Pbom::VERSION
  end

  def test_downloads_a_shared_citation_file_only_once
    purls = %w[pkg:npm/plugin-one@1.0.0 pkg:npm/plugin-two@1.0.0 pkg:npm/plugin-three@1.0.0]
    sbom = {
      'packages' => purls.map do |purl|
        { 'externalRefs' => [{ 'referenceType' => 'purl', 'referenceLocator' => purl }] }
      end
    }
    repo = { 'full_name' => 'example/plugins', 'default_branch' => 'main' }
    shared_url = 'https://raw.githubusercontent.com/example/plugins/main/CITATION.cff'
    separate_url = 'https://raw.githubusercontent.com/example/plugins/main/extra/CITATION.cff'
    citation = File.read(File.expand_path('../CITATION.cff', __dir__))
    downloads = []
    response = Struct.new(:status, :body)
    get = lambda do |url|
      if url.start_with?('https://packages.ecosyste.ms/')
        path = url.end_with?(purls.last) ? 'extra/CITATION.cff' : 'CITATION.cff'
        metadata = repo.merge('metadata' => { 'files' => { 'citation' => path } })
        response.new(200, JSON.generate([{ 'repo_metadata' => metadata }]))
      else
        downloads << url
        response.new(200, citation)
      end
    end

    generator = ::Pbom::Generator.new
    capture_io do
      generator.stub(:load_sbom, sbom) do
        Faraday.stub(:get, get) { generator.load_purls }
      end
    end

    assert_equal [shared_url, separate_url], downloads
    assert_equal purls, generator.packages.map(&:purl)
    assert generator.packages.all? { |package| package.generate_bib_entry.include?("PBOM") }
  end
end
