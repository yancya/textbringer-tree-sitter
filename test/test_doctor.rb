# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/unbundled_env"

# Load the CLI module
load File.expand_path("../exe/textbringer-tree-sitter", __dir__)

class TestDoctor < Minitest::Test
  include UnbundledEnv

  CLI = TextbringerTreeSitterCLI

  def setup
    @temp_home = Dir.mktmpdir
    @original_home = ENV["HOME"]
    ENV["HOME"] = @temp_home
  end

  def teardown
    ENV["HOME"] = @original_home
    FileUtils.rm_rf(@temp_home) if @temp_home && File.exist?(@temp_home)
  end

  def test_runs_without_crashing_with_no_parsers_installed
    report = CLI.doctor_report(check_upstream: false)
    assert_kind_of String, report
    assert_match(/Platform/, report)
    assert_match(/Parser directory/, report)
  end

  def test_reports_parser_directory
    report = CLI.doctor_report(check_upstream: false)
    assert_match(/#{Regexp.escape(CLI.parser_dir)}/, report)
  end

  def test_reports_installed_parser_with_size_and_mtime
    FileUtils.mkdir_p(CLI.parser_dir)
    dummy = File.join(CLI.parser_dir, "libtree-sitter-ruby#{CLI.dylib_ext}")
    File.write(dummy, "not a real parser, just bytes")

    report = CLI.doctor_report(check_upstream: false)
    assert_match(/ruby/, report)
    assert_match(/bytes|KB|B\b/, report)
  end

  def test_reports_unloadable_parser_as_warning
    FileUtils.mkdir_p(CLI.parser_dir)
    dummy = File.join(CLI.parser_dir, "libtree-sitter-ruby#{CLI.dylib_ext}")
    File.write(dummy, "not a real shared library")

    report = CLI.doctor_report(check_upstream: false)
    assert_match(/warning|fail|error/i, report)
  end

  def test_reports_missing_node_map_for_language_without_default_map
    FileUtils.mkdir_p(CLI.parser_dir)
    dummy = File.join(CLI.parser_dir, "libtree-sitter-zig#{CLI.dylib_ext}")
    File.write(dummy, "not a real parser")

    report = CLI.doctor_report(check_upstream: false)
    assert_match(/zig/, report)
    assert_match(/no node map|missing node map/i, report)
  end

  def test_reports_checksum_status
    FileUtils.mkdir_p(CLI.parser_dir)
    dummy = File.join(CLI.parser_dir, "libtree-sitter-ruby#{CLI.dylib_ext}")
    File.write(dummy, "content")
    CLI.save_checksums({ "https://example.com/tarball.tar.gz" => "deadbeef" })

    report = CLI.doctor_report(check_upstream: false)
    assert_match(/checksum/i, report)
  end

  def test_does_not_crash_on_non_string_checksum_value
    CLI.save_checksums({ "https://example.com/tarball.tar.gz" => 12_345 })

    report = CLI.doctor_report(check_upstream: false)
    assert_match(/12345|12_345/, report)
  end

  def test_does_not_crash_on_malformed_checksums_json
    FileUtils.mkdir_p(File.dirname(CLI.checksums_file))
    File.write(CLI.checksums_file, "{ not valid json")

    report = CLI.doctor_report(check_upstream: false)
    assert_match(/could not read checksum file/i, report)
    assert_equal false, CLI.doctor(strict: true, check_upstream: false)
  end

  def test_reports_checksums_json_that_is_not_an_object
    FileUtils.mkdir_p(File.dirname(CLI.checksums_file))
    File.write(CLI.checksums_file, "null")

    assert_match(/malformed checksum file/, CLI.doctor_report(check_upstream: false))
    assert_equal false, CLI.doctor(strict: true, check_upstream: false)
  end

  FakeLanguage = Struct.new(:version)

  # Runs the block with a parser file in place and Language.load stubbed;
  # returns the names Language.load was called with.
  def with_loadable_parser(name, version: 14, error: nil)
    require "tree_sitter"
    FileUtils.mkdir_p(CLI.parser_dir)
    File.write(File.join(CLI.parser_dir, "libtree-sitter-#{name}#{CLI.dylib_ext}"), "stub")
    names = []
    loader = lambda do |lang, _path|
      raise ::TreeSitter::LanguageLoadError, error if error

      names << lang
      FakeLanguage.new(version)
    end
    ::TreeSitter::Language.stub(:load, loader) { yield }
    names
  end

  def test_load_error_with_binary_message_is_reported
    message = "Could not load symbol\nReason: k\xFF%8".b
    with_loadable_parser("ruby", error: message) do
      assert_match(/failed to load parser: Could not load symbol$/, CLI.doctor_report(check_upstream: false))
      assert_equal false, CLI.doctor(strict: true, check_upstream: false)
    end
  end

  def test_healthy_parser_passes_strict
    with_loadable_parser("ruby") do
      report = CLI.doctor_report(check_upstream: false)
      refute_match(/warning/, report)
      assert_match(/node map: bundled default/, report)
      assert_equal true, CLI.doctor(strict: true, check_upstream: false)
    end
  end

  def test_parser_outside_the_supported_abi_range_fails_strict
    with_loadable_parser("ruby", version: 99) do
      assert_match(/LANGUAGE_VERSION 99 outside supported range/, CLI.doctor_report(check_upstream: false))
      assert_equal false, CLI.doctor(strict: true, check_upstream: false)
    end
  end

  def test_missing_node_map_alone_does_not_fail_strict
    with_loadable_parser("zig") do
      assert_match(/no node map/, CLI.doctor_report(check_upstream: false))
      assert_equal true, CLI.doctor(strict: true, check_upstream: false)
    end
  end

  # The editor loads parsers by their C symbol name, so doctor must too.
  def test_loads_parsers_by_the_name_the_editor_uses
    names = with_loadable_parser("embedded-template") { CLI.doctor_report(check_upstream: false) }
    assert_equal ["embedded_template"], names
  end

  # Bundler loads Pathname, which hides a missing require from the other tests.
  # Clear all Bundler/Ruby startup env vars (including BUNDLER_SETUP, which
  # RubyGems reads to reload Bundler even when RUBYOPT is unset).
  def test_cli_loads_tree_sitter_without_bundler
    FileUtils.mkdir_p(CLI.parser_dir)
    File.write(File.join(CLI.parser_dir, "libtree-sitter-ruby#{CLI.dylib_ext}"), "broken")
    exe = File.expand_path("../exe/textbringer-tree-sitter", __dir__)
    load_path = $LOAD_PATH.flat_map { |dir| ["-I", dir.to_s] }

    out, = Open3.capture2e(unbundled_env, RbConfig.ruby, *load_path, exe, "generate-map", "ruby")

    assert_match(/Could not load shared library/, out)
    refute_match(/NoMethodError|NameError/, out)
  end

  def test_skips_network_check_when_disabled
    report = CLI.doctor_report(check_upstream: false)
    refute_match(/latest.*release/i, report)
  end

  def test_exit_code_zero_by_default_even_with_problems
    FileUtils.mkdir_p(CLI.parser_dir)
    dummy = File.join(CLI.parser_dir, "libtree-sitter-ruby#{CLI.dylib_ext}")
    File.write(dummy, "broken")

    assert_equal true, CLI.doctor(strict: false, check_upstream: false)
  end

  def test_exit_code_nonzero_in_strict_mode_with_problems
    FileUtils.mkdir_p(CLI.parser_dir)
    dummy = File.join(CLI.parser_dir, "libtree-sitter-ruby#{CLI.dylib_ext}")
    File.write(dummy, "broken")

    assert_equal false, CLI.doctor(strict: true, check_upstream: false)
  end

  def test_exit_code_true_in_strict_mode_with_no_problems
    assert_equal true, CLI.doctor(strict: true, check_upstream: false)
  end
end
