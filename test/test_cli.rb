# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "open3"

class TestCli < Minitest::Test
  URL = "https://example.invalid/project.git"

  def setup
    @dir = Dir.mktmpdir("pbom-test")
    @source = File.join(@dir, "source")
    @output = File.join(@dir, "output")
    @scanned = File.join(@dir, "scanned")
    Dir.mkdir(@output)

    # Stand in for Syft, recording the directory it actually received.
    scanner = File.join(@dir, "syft")
    File.write(scanner, <<~'SCRIPT')
      #!/usr/bin/env ruby
      abort unless ARGV.first == "scan" && File.file?(File.join(ARGV[1], "project.txt"))
      File.write(ENV.fetch("SCANNED"), ARGV[1])
      exit 1 if ENV["FAIL_SCAN"]
      File.write(ARGV.last.delete_prefix("spdx-json="), '{"packages":[]}')
    SCRIPT
    File.chmod(0o755, scanner)
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def test_url_scans_a_temporary_clone_and_keeps_the_output
    create_project
    @output = File.join(@dir, "output with spaces")
    Dir.mkdir(@output)
    _, error, status = generate("--url", URL)

    assert status.success?, error
    checkout = File.read(@scanned)
    refute_equal @source, checkout
    refute_path_exists checkout
    assert_path_exists File.join(@output, "references.bib")
    assert_path_exists File.join(@output, "sbom.json")
  end

  def test_input_still_scans_the_original_directory
    create_project
    _, error, status = generate("--input", @source)
    assert status.success?, error
    assert_equal @source, File.read(@scanned)
    assert_path_exists @source
  end

  def test_url_and_input_are_mutually_exclusive
    _, error, status = generate("--input", @source, "--url", URL)
    refute status.success?
    assert_match(/--input.*--url/, error)
    refute_path_exists @scanned
  end

  def test_rejects_invalid_and_non_https_urls
    ["not a URL", "file:///example"].each do |url|
      _, error, status = generate("--url", url)
      refute status.success?
      assert_match(/HTTPS/, error)
      refute_path_exists @scanned
    end
  end

  def test_clone_failure_stops_before_scanning
    _, error, status = generate("--url", URL)
    refute status.success?
    assert_match(/clone/i, error)
    refute_path_exists @scanned
  end

  def test_failed_scan_removes_the_clone_and_does_not_reuse_old_output
    create_project
    File.write(File.join(@output, "sbom.json"), '{"packages":[]}')
    _, error, status = generate("--url", URL, fail_scan: true)
    refute status.success?
    assert_match(/syft/i, error)
    refute_path_exists File.read(@scanned)
    refute_path_exists File.join(@output, "references.bib")
  end

  private

  def create_project
    system("git", "init", "-q", "--template=", @source, exception: true)
    File.write(File.join(@source, "project.txt"), "example")
    system("git", "-C", @source, "add", "project.txt", exception: true)
    system("git", "-C", @source, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
           "-c", "commit.gpgSign=false", "-c", "core.hooksPath=#{File::NULL}", "commit", "-qm", "Fixture", exception: true)
  end

  def generate(*args, fail_scan: false)
    # Exercise Git itself without contacting a remote server.
    env = {
      "GIT_CONFIG_NOSYSTEM" => "1", "GIT_CONFIG_GLOBAL" => File::NULL,
      "GIT_ALLOW_PROTOCOL" => "file", "GIT_CONFIG_COUNT" => "1",
      "GIT_CONFIG_KEY_0" => "url.file://#{@source}.insteadOf", "GIT_CONFIG_VALUE_0" => URL,
      "PATH" => [@dir, ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
      "SCANNED" => @scanned, "FAIL_SCAN" => fail_scan ? "1" : nil
    }
    cli = File.expand_path("../exe/pbom", __dir__)
    Open3.capture3(env, RbConfig.ruby, cli, "generate", *args, "--output", @output)
  end
end
