# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require_relative "support/unbundled_env"

class TestCLIExecution < Minitest::Test
  include UnbundledEnv

  def test_help_via_bundle_exec
    out, err, status = Open3.capture3("bundle", "exec", "textbringer-tree-sitter", "help")
    assert status.success?, "CLI should exit successfully, stderr: #{err}"
    assert_match(/Usage:/, out, "CLI should display usage information")
  end

  def test_path_via_bundle_exec
    out, err, status = Open3.capture3("bundle", "exec", "textbringer-tree-sitter", "path")
    assert status.success?, "CLI should exit successfully, stderr: #{err}"
    assert_match(/parsers/, out, "CLI should display parser directory path")
  end

  def test_no_args_shows_help_via_bundle_exec
    out, err, status = Open3.capture3("bundle", "exec", "textbringer-tree-sitter")
    assert status.success?, "CLI should exit successfully, stderr: #{err}"
    assert_match(/Usage:/, out, "CLI should display usage information when no args")
  end

  # ruby_tree_sitter 2.1.1 calls Pathname() without requiring it. Bundler loads
  # pathname as a side effect, so only the gem-installed CLI on Ruby < 4.0
  # (where Pathname is not built in) hit it: doctor and generate-map died with
  # NoMethodError as soon as they required tree_sitter.
  def test_cli_loads_pathname_without_bundler
    exe = File.expand_path("../exe/textbringer-tree-sitter", __dir__)
    out, status = Open3.capture2e(
      unbundled_env,
      RbConfig.ruby, "-e", "load ARGV[0]; print [defined?(Bundler), defined?(Pathname)].inspect", exe
    )
    assert status.success?, out
    assert_equal '[nil, "constant"]', out
  end
end
