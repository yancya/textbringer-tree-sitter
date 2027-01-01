# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "fileutils"
require "rbconfig"
require "tmpdir"
require_relative "support/unbundled_env"

class TestAppendNodeMapSuggestions < Minitest::Test
  include UnbundledEnv

  SCRIPT = File.expand_path("../scripts/append_node_map_suggestions.rb", __dir__)
  MAP = "lib/textbringer/tree_sitter/node_maps/ruby.rb"
  ORIGINAL = <<~RUBY
    RUBY_FEATURES = {
      keyword: %i[def end defined?],
    }.freeze
  RUBY

  def setup
    @dir = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@dir, File.dirname(MAP)))
    File.write(File.join(@dir, MAP), ORIGINAL)
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def run_script(*args)
    Open3.capture3(unbundled_env, RbConfig.ruby, SCRIPT, *args, chdir: @dir)
  end

  def content
    File.read(File.join(@dir, MAP))
  end

  def test_appends_only_comments
    _, err, status = run_script("ruby", "2026-12-31", "new_string", "mystery")

    assert status.success?, err
    assert content.start_with?(ORIGINAL)
    added = content.delete_prefix(ORIGINAL).lines(chomp: true).reject(&:empty?)
    assert_equal ["# NEW 2026-12-31 (auto-suggested, review before enabling):",
                  "#   new_string => :string", "#   mystery (unmapped)"], added
  end

  def test_skips_mapped_and_already_suggested_nodes
    run_script("ruby", "2026-12-31", "new_string", "mystery")
    before = content
    run_script("ruby", "2027-01-07", "def", "defined?", "new_string", "mystery")
    assert_equal before, content

    run_script("ruby", "2026-12-31", "mystery", "another")
    assert_equal 1, content.scan("mystery").size
    assert_includes content, "#   another (unmapped)"
  end

  def test_no_nodes_leaves_the_file_unchanged
    _, _, status = run_script("ruby", "2026-12-31")

    assert status.success?
    assert_equal ORIGINAL, content
  end

  def test_rejects_names_that_could_escape_the_comment
    ["evil\nputs :code", "a b", "", "#{'x'}\u3042"].each do |name|
      _, err, status = run_script("ruby", "2026-12-31", "good", name)

      refute status.success?, name.inspect
      assert_match(/invalid name/, err)
      assert_equal ORIGINAL, content
    end
  end

  def test_unknown_language_fails
    _, err, status = run_script("nonexistent", "2026-12-31", "node")

    refute status.success?
    assert_match(/not found/, err)
  end
end
