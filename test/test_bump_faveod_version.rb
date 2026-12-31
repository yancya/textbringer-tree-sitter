# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "fileutils"
require "tmpdir"

class TestBumpFaveodVersion < Minitest::Test
  SCRIPT = File.expand_path("../scripts/bump_faveod_version.sh", __dir__)
  WORKFLOW_FILE = ".github/workflows/sync-upstream.yml"
  TARGET_FILES = %w[
    ext/textbringer_tree_sitter/extconf.rb
    scripts/build_parsers.sh
    scripts/download_parsers.sh
    exe/textbringer-tree-sitter
  ].freeze

  def setup
    @dir = Dir.mktmpdir
    (TARGET_FILES + [WORKFLOW_FILE]).each do |relative|
      dest = File.join(@dir, relative)
      FileUtils.mkdir_p(File.dirname(dest))
      FileUtils.cp(File.expand_path("../#{relative}", __dir__), dest)
    end
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def run_bump(*args)
    Open3.capture3("bash", SCRIPT, *args, chdir: @dir)
  end

  def test_rewrites_only_the_four_non_workflow_files
    workflow_before = File.read(File.join(@dir, WORKFLOW_FILE))

    _out, err, status = run_bump("v5.6")
    assert status.success?, "script should exit successfully, stderr: #{err}"

    TARGET_FILES.each do |relative|
      content = File.read(File.join(@dir, relative))
      refute_match(/v5\.5/, content, "#{relative} should no longer reference the old version")
      assert_match(/v5\.6/, content, "#{relative} should reference the new version")
    end

    assert_equal workflow_before, File.read(File.join(@dir, WORKFLOW_FILE)),
                 "workflow file must remain untouched"
  end

  def test_rewrites_when_cli_lags_at_v5_0
    cli_path = File.join(@dir, "exe/textbringer-tree-sitter")
    File.write(cli_path, File.read(cli_path).sub('FAVEOD_VERSION = "v5.5"', 'FAVEOD_VERSION = "v5.0"'))

    _out, err, status = run_bump("v5.6")
    assert status.success?, "script should allow initial CLI lag, stderr: #{err}"

    TARGET_FILES.each do |relative|
      content = File.read(File.join(@dir, relative))
      assert_match(/v5\.6/, content, "#{relative} should be updated to v5.6")
    end
  end

  def test_rejects_malformed_version
    ["5.6", "v5", "v5.6.0-rc1", 'v5.6";echo pwned;#', ""].each do |bad|
      _out, err, status = run_bump(bad)
      refute status.success?, "script should reject #{bad.inspect}"
      assert_match(/invalid/i, err)
    end
  end

  def test_fails_atomically_when_assignment_is_missing_or_duplicated
    extconf = File.join(@dir, "ext/textbringer_tree_sitter/extconf.rb")
    build_sh = File.join(@dir, "scripts/build_parsers.sh")
    original_extconf = File.read(extconf)

    # Missing assignment in build_parsers.sh
    File.write(build_sh, File.read(build_sh).sub(/^FAVEOD_VERSION="v5\.5"$/, "# removed"))
    _out, err, status = run_bump("v5.6")
    refute status.success?, "script should fail when assignment is missing"
    assert_match(/found 0/, err)
    assert_equal original_extconf, File.read(extconf), "no file should be modified on validation failure"

    # Duplicated assignment in build_parsers.sh
    File.write(build_sh, "FAVEOD_VERSION=\"v5.5\"\nFAVEOD_VERSION=\"v5.5\"\n")
    _out, err, status = run_bump("v5.6")
    refute status.success?, "script should fail when assignment is duplicated"
    assert_match(/found 2/, err)
    assert_equal original_extconf, File.read(extconf), "no file should be modified on duplicate assignment"
  end

  def test_idempotent_when_rerun_with_same_version
    run_bump("v5.6")
    snapshots = TARGET_FILES.to_h { |f| [f, File.read(File.join(@dir, f))] }

    _out, err, status = run_bump("v5.6")
    assert status.success?, "re-running with the same version should not fail, stderr: #{err}"

    TARGET_FILES.each do |relative|
      assert_equal snapshots[relative], File.read(File.join(@dir, relative))
    end
  end
end
