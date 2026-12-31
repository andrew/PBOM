# frozen_string_literal: true

require_relative "pbom/version"
require_relative "pbom/package"
require 'json'
require 'tmpdir'
require 'uri'

module Pbom
  class Error < StandardError; end
  
  class Generator
    attr_reader :input_path, :output_path, :packages

    def initialize(input_path: nil, output_path: '.', url: nil)
      raise Error, "Use either --input or --url, not both" if input_path && url

      @url = url
      @input_path = input_path || '.'
      @output_path = output_path
      @packages = []
    end

    def generate
      generate_sbom

      load_purls

      generate_references_bib
      puts ""
      puts "PBOM generated at #{output_path}"
      puts "  - #{packages.count} unique packages found"
      puts "  - sbom.json"
      puts "  - references.bib"
      puts
      puts "To cite all packages in your research, add the following to your LaTeX document:"
      puts
      puts generate_cite_list
      puts
    end

    def load_purls
      citation_cache = {}
      load_sbom['packages'].map do |artifact|
        next if artifact.nil? || artifact['externalRefs'].nil?
        purl = artifact['externalRefs'].find { |ref| ref['referenceType'] == 'purl' }&.fetch('referenceLocator', nil)
        if purl
          next if @packages.any? { |pkg| pkg.matches?(purl) }
          @packages << Package.new(purl, citation_cache: citation_cache)
        end
      end
    end

    def generate_sbom
      return scan(input_path) unless @url

      uri = URI.parse(@url)
      raise Error, "Expected an HTTPS Git URL" unless uri.is_a?(URI::HTTPS) && uri.host

      Dir.mktmpdir("pbom-") do |checkout|
        cloned = system("git", "clone", "--quiet", "--depth", "1", "--", @url, checkout)
        raise Error, "Could not clone the repository" unless cloned

        scan(checkout)
      end
    rescue URI::InvalidURIError
      raise Error, "Expected an HTTPS Git URL"
    end

    def load_sbom
      JSON.parse(File.read("#{output_path}/sbom.json"))
    end

    def generate_references_bib
      File.open("#{output_path}/references.bib", "w") do |f|
        packages.each do |package|
          bib = package.generate_bib_entry
          package.ref_name = package.extract_ref(bib)
          f.puts bib
        end
      end
    end

    def generate_cite_list
      packages.map(&:to_cite).join(", ")
    end

    private

    def scan(path)
      output = "spdx-json=#{File.join(output_path, 'sbom.json')}"
      scanned = system("syft", "scan", path.to_s, "-o", output, out: File::NULL, err: File::NULL)
      raise Error, "Syft scan failed" unless scanned
    end
  end
end
