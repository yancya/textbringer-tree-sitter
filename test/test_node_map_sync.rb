# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "fileutils"
require "tmpdir"

class TestNodeMapSync < Minitest::Test
  MAP = "lib/textbringer/tree_sitter/node_maps/ruby.rb"

  def setup
    @dir = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@dir, File.dirname(MAP)))
    File.write(File.join(@dir, MAP), "KEYWORDS = %i[defined?]\n")
    FileUtils.ln_s(File.expand_path("../scripts", __dir__), @dir)
    %w[gh git bundle curl].each do |cmd|
      path = File.join(@dir, cmd)
      File.write(path, <<~SH)
        #!/bin/sh
        echo "#{cmd} $*" >> calls
        case "#{cmd} $*" in
          "git diff "*|"git --no-pager diff "*|"bundle exec rake test") exit 0 ;;
          *) exit 1 ;;
        esac
      SH
      FileUtils.chmod(0o755, path)
    end
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def run_sync(nodes, lang = "ruby")
    env = { "RUBYOPT" => nil, "PATH" => "#{@dir}:#{ENV.fetch('PATH')}", "SIMULATE_LANG" => lang,
            "SIMULATE_NODES" => nodes, "DRY_RUN" => "true", "GITHUB_OUTPUT" => "output" }
    Open3.capture3(env, "bash", "-ec", <<~SH, chdir: @dir)
      ruby scripts/check_node_maps.rb
      if grep -qx has_new_nodes=true output; then bash scripts/open_node_map_pr.sh; fi
    SH
  end

  def test_offline_preview
    FileUtils.mkdir_p(File.join(@dir, "tmp/grammars"))
    File.write(File.join(@dir, "tmp/grammars/stale-new-nodes.txt"), "old\n")
    _, err, status = run_sync("defined? new_string new_string mystery")
    assert status.success?, err
    content = File.read(File.join(@dir, MAP))
    assert_equal 1, content.scan("#   new_string => :string").size
    assert_includes content, "#   mystery (unmapped)"
    refute_includes content, "#   defined?"
    assert_includes File.read(File.join(@dir, "calls")), "bundle exec rake test"
  end

  def test_upstream_only_suggests_named_leaves
    File.write(File.join(@dir, "curl"), <<~SH)
      #!/bin/sh
      case "$*" in
        */tree-sitter-ruby/main/*) ;;
        *) exit 1 ;;
      esac
      cat <<'JSON'
      [
        {"type":"leaf","named":true},
        {"type":"_hidden","named":true},
        {"type":"literal","named":false},
        {"type":"container","named":true,"children":{}},
        {"type":"abstract","named":true,"subtypes":[{}]},
        {"type":"field","named":true,"fields":{"x":{}}}
      ]
      JSON
    SH
    _, err, status = run_sync("", "")
    assert status.success?, err
    assert_equal "leaf\n", File.read(File.join(@dir, "tmp/grammars/ruby-new-nodes.txt"))
  end

  def test_total_fetch_failure_is_not_a_clean_report
    _, err, status = run_sync("", "")
    refute status.success?
    assert_includes err, "No grammars fetched"
  end

  def test_no_change
    _, err, status = run_sync("defined?")
    assert status.success?, err
    assert_equal "has_new_nodes=false\n", File.read(File.join(@dir, "output"))
    refute File.exist?(File.join(@dir, "calls"))
  end

  def test_invalid_simulation_fails_before_fetch_or_append
    [["ruby", "one\ntwo"], ["../ruby", "one"], ["", "one"], ["ruby", "  "]].each do |lang, nodes|
      _, err, status = run_sync(nodes, lang)
      refute status.success?
      assert_match(/Invalid simulation/, err)
      refute File.exist?(File.join(@dir, "calls"))
    end
  end
end
