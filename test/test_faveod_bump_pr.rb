# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

require_relative "../scripts/faveod_bump_pr"

class TestFaveodBumpPR < Minitest::Test
  SCRIPT = File.expand_path("../scripts/faveod_bump_pr.rb", __dir__)
  REPO_ROOT = File.expand_path("..", __dir__)
  WORKFLOW_FILE = ".github/workflows/sync-upstream.yml"
  COPY_FILES = (FaveodBumpPR::TARGET_PATHS + [WORKFLOW_FILE]).freeze

  def setup
    @tmpdir = Dir.mktmpdir("faveod-bump-pr-test")
    @bare_repo = File.join(@tmpdir, "origin.git")
    @work_repo = File.join(@tmpdir, "work")
    @stub_bin = File.join(@tmpdir, "bin")
    @gh_state = File.join(@tmpdir, "gh_state.json")
    @gh_log = File.join(@tmpdir, "gh_calls.log")
    FileUtils.mkdir_p(@stub_bin)

    init_git_repos
    install_gh_stub
  end

  def teardown
    FileUtils.remove_entry(@tmpdir)
  end

  def init_git_repos
    git!("init", "--bare", @bare_repo, chdir: @tmpdir)
    FileUtils.mkdir_p(@work_repo)
    git!("init", "-b", "main", chdir: @work_repo)
    git!("config", "user.name", "Test User", chdir: @work_repo)
    git!("config", "user.email", "test@example.com", chdir: @work_repo)

    COPY_FILES.each do |relative|
      dest = File.join(@work_repo, relative)
      FileUtils.mkdir_p(File.dirname(dest))
      FileUtils.cp(File.join(REPO_ROOT, relative), dest)
    end

    git!("add", ".", chdir: @work_repo)
    git!("commit", "-m", "initial fixture", chdir: @work_repo)
    git!("remote", "add", "origin", @bare_repo, chdir: @work_repo)
    git!("push", "-u", "origin", "main", chdir: @work_repo)
  end

  def write_gh_state(state)
    File.write(@gh_state, JSON.pretty_generate(state))
  end

  def read_gh_state
    JSON.parse(File.read(@gh_state))
  end

  def read_gh_calls
    return [] unless File.exist?(@gh_log)

    File.readlines(@gh_log, chomp: true).map { |line| JSON.parse(line) }
  end

  def install_gh_stub
    write_gh_state({
      "prs" => [],
      "issues_pages" => [[]],
      "create_pr_fail" => false,
      "create_pr_race_open" => false,
      "next_pr_number" => 200,
      "next_issue_number" => 300,
      "comments" => []
    })

    stub_path = File.join(@stub_bin, "gh")
    File.write(stub_path, <<~RUBY)
      #!#{RbConfig.ruby}
      # frozen_string_literal: true
      require "json"

      state_file = ENV.fetch("STUB_GH_STATE")
      log_file = ENV.fetch("STUB_GH_LOG")
      File.open(log_file, "a") { |f| f.puts(JSON.generate(ARGV)) }
      state = JSON.parse(File.read(state_file))

      if ARGV[0] == "pr" && ARGV[1] == "list"
        puts JSON.generate(state["prs"])
        exit 0
      elsif ARGV[0] == "pr" && ARGV[1] == "create"
        args = {}
        i = 2
        while i < ARGV.length
          if ARGV[i].start_with?("--")
            args[ARGV[i]] = ARGV[i + 1]
            i += 2
          else
            i += 1
          end
        end

        if state["create_pr_race_open"]
          num = state["next_pr_number"]
          state["next_pr_number"] = num + 1
          state["prs"] << {
            "number" => num,
            "state" => "OPEN",
            "url" => "https://github.com/example/repo/pull/\#{num}",
            "headRefName" => args["--head"],
            "isCrossRepository" => false,
            "title" => args["--title"],
            "body" => args["--body"]
          }
          File.write(state_file, JSON.pretty_generate(state))
          warn "simulated API timeout after PR creation"
          exit 1
        end

        if state["create_pr_fail"]
          warn "simulated gh pr create failure"
          exit 1
        end

        num = state["next_pr_number"]
        state["next_pr_number"] = num + 1
        url = "https://github.com/example/repo/pull/\#{num}"
        state["prs"] << {
          "number" => num,
          "state" => "OPEN",
          "url" => url,
          "headRefName" => args["--head"],
          "isCrossRepository" => false,
          "title" => args["--title"],
          "body" => args["--body"]
        }
        File.write(state_file, JSON.pretty_generate(state))
        puts url
        exit 0
      elsif ARGV[0] == "api"
        pages = state["issues_pages"] || [[]]
        print pages.map { |p| JSON.generate(p) }.join
        exit 0
      elsif ARGV[0] == "issue" && ARGV[1] == "create"
        args = {}
        i = 2
        while i < ARGV.length
          if ARGV[i].start_with?("--")
            args[ARGV[i]] = ARGV[i + 1]
            i += 2
          else
            i += 1
          end
        end
        num = state["next_issue_number"]
        state["next_issue_number"] = num + 1
        url = "https://github.com/example/repo/issues/\#{num}"
        state["issues_pages"] << [{
          "number" => num,
          "title" => args["--title"],
          "body" => args["--body"]
        }]
        File.write(state_file, JSON.pretty_generate(state))
        puts url
        exit 0
      elsif ARGV[0] == "issue" && ARGV[1] == "comment"
        num = ARGV[2].to_i
        body_idx = ARGV.index("--body")
        state["comments"] << { "number" => num, "body" => ARGV[body_idx + 1] }
        File.write(state_file, JSON.pretty_generate(state))
        exit 0
      else
        warn "Unexpected gh invocation: \#{ARGV.inspect}"
        exit 1
      end
    RUBY
    FileUtils.chmod(0o755, stub_path)
  end

  def write_release_json(tag:, assets: nil)
    numeric = tag.delete_prefix("v")
    assets ||= [
      "tree-sitter-parsers-#{numeric}-linux-x64.tar.gz",
      "tree-sitter-parsers-#{numeric}-macos-arm64.tar.gz"
    ]
    path = File.join(@tmpdir, "release_#{tag.gsub(/[^A-Za-z0-9._-]/, '_')}.json")
    payload = {
      "tag_name" => tag,
      "html_url" => "https://github.com/Faveod/tree-sitter-parsers/releases/tag/#{tag}",
      "assets" => assets.map { |name| { "name" => name } }
    }
    File.write(path, JSON.pretty_generate(payload))
    path
  end

  def run_script(*args, env: {}, chdir: @work_repo)
    merged_env = {
      "PATH" => "#{@stub_bin}:#{ENV['PATH']}",
      "STUB_GH_STATE" => @gh_state,
      "STUB_GH_LOG" => @gh_log
    }.merge(env)
    Open3.capture3(merged_env, RbConfig.ruby, SCRIPT, *args, chdir: chdir)
  end

  def git!(*args, chdir:)
    out, err, status = Open3.capture3("git", *args, chdir: chdir)
    raise "git #{args.join(' ')} failed: #{err}" unless status.success?

    out
  end

  def remote_heads
    out = git!("ls-remote", "--heads", @bare_repo, chdir: @tmpdir)
    out.lines(chomp: true).to_h do |line|
      sha, ref = line.split(/\s+/, 2)
      [ref.delete_prefix("refs/heads/"), sha]
    end
  end

  # --- check subcommand ---

  def test_check_reports_noop_for_same_version
    json = write_release_json(tag: "v5.5")
    out, err, status = run_script("check", "--release-json", json)

    assert status.success?, err
    assert_includes out, "current_release=v5.5"
    assert_includes out, "latest_release=v5.5"
    assert_includes out, "new_release=false"
    assert_includes out, "action=noop"
  end

  def test_check_warns_and_exits_zero_for_older_version
    json = write_release_json(tag: "v5.4")
    out, err, status = run_script("check", "--release-json", json)

    assert status.success?, err
    assert_includes out, "new_release=false"
    assert_includes out, "action=older"
    assert_match(/older than current v5\.5/, err)
  end

  def test_check_uses_gem_version_for_numeric_comparison
    # v5.10 > v5.5 (lexicographically "5.10" < "5.5", so Gem::Version is essential)
    json = write_release_json(tag: "v5.10")
    out, err, status = run_script("check", "--release-json", json)

    assert status.success?, err
    assert_includes out, "new_release=true"
    assert_includes out, "action=bump"
  end

  def test_check_rejects_malformed_or_shell_injection_tag
    ['v5.6";curl${IFS}evil;#', "5.6", "v5", "v5.6.0-rc1", ""].each do |bad|
      json = write_release_json(tag: bad, assets: [])
      _out, err, status = run_script("check", "--release-json", json)

      refute status.success?, "expected failure for #{bad.inspect}"
      assert_match(/Invalid Faveod release tag/, err)
    end
  end

  def test_check_fails_when_required_assets_are_missing
    json = write_release_json(tag: "v5.6", assets: ["tree-sitter-parsers-5.6-linux-x64.tar.gz"])
    _out, err, status = run_script("check", "--release-json", json)

    refute status.success?
    assert_match(/missing required asset.*macos-arm64/, err)
  end

  def test_check_fails_on_invalid_json
    bad_json = File.join(@tmpdir, "broken.json")
    File.write(bad_json, "{not valid json")
    _out, err, status = run_script("check", "--release-json", bad_json)

    refute status.success?
    assert_match(/Invalid release metadata JSON/, err)
  end

  def test_check_fails_on_http_error
    error_response = Net::HTTPInternalServerError.new("1.1", "500", "Internal Server Error")
    FaveodBumpPR.stub(:http_get_with_redirects, ->(_uri, **_kw) { error_response }) do
      err = assert_raises(FaveodBumpPR::Error) do
        FaveodBumpPR.check_release(root_dir: @work_repo)
      end
      assert_match(/HTTP 500/, err.message)
    end
  end

  def test_check_writes_github_output
    json = write_release_json(tag: "v5.6")
    gh_out = File.join(@tmpdir, "github_output.txt")
    _out, err, status = run_script("check", "--release-json", json, "--github-output", gh_out)

    assert status.success?, err
    content = File.read(gh_out)
    assert_includes content, "current_release=v5.5\n"
    assert_includes content, "latest_release=v5.6\n"
    assert_includes content, "new_release=true\n"
    assert_includes content, "action=bump\n"
  end

  # --- open-pr dry-run & end-to-end simulation ---

  def test_open_pr_dry_run_shows_four_file_diff_without_mutating_repo
    # Simulate CLI still at v5.0 as in #102's design scenario
    cli_path = File.join(@work_repo, "exe/textbringer-tree-sitter")
    File.write(cli_path, File.read(cli_path).sub('FAVEOD_VERSION = "v5.5"', 'FAVEOD_VERSION = "v5.0"'))
    git!("add", "exe/textbringer-tree-sitter", chdir: @work_repo)
    git!("commit", "-m", "simulate CLI at v5.0", chdir: @work_repo)
    git!("push", "origin", "main", chdir: @work_repo)

    before_heads = remote_heads
    before_head_sha = git!("rev-parse", "HEAD", chdir: @work_repo).strip
    json = write_release_json(tag: "v5.6")

    out, err, status = run_script(
      "open-pr", "--dry-run",
      "--release-json", json,
      "--run-url", "https://github.com/example/repo/actions/runs/42"
    )

    assert status.success?, err
    assert_includes out, "=== Dry Run: Faveod Bump PR ==="
    assert_includes out, "Head branch:     auto/faveod-v5.6"
    assert_includes out, "ext/textbringer_tree_sitter/extconf.rb: v5.5 -> v5.6"
    assert_includes out, "exe/textbringer-tree-sitter: v5.0 -> v5.6"
    assert_includes out, "a/scripts/build_parsers.sh"
    assert_includes out, "a/scripts/download_parsers.sh"
    refute_includes out, "a/.github/workflows/sync-upstream.yml"
    assert_includes out, "https://github.com/example/repo/actions/runs/42"

    # Zero side effects
    assert_equal before_heads, remote_heads
    assert_equal before_head_sha, git!("rev-parse", "HEAD", chdir: @work_repo).strip
    assert_equal "", git!("status", "--porcelain", chdir: @work_repo)
    assert_empty read_gh_state["prs"]
  end

  def test_open_pr_creates_four_file_commit_normal_push_and_pr_then_idempotent_on_rerun
    # Simulate CLI lagging at v5.0
    cli_path = File.join(@work_repo, "exe/textbringer-tree-sitter")
    File.write(cli_path, File.read(cli_path).sub('FAVEOD_VERSION = "v5.5"', 'FAVEOD_VERSION = "v5.0"'))
    git!("add", "exe/textbringer-tree-sitter", chdir: @work_repo)
    git!("commit", "-m", "simulate CLI at v5.0", chdir: @work_repo)
    git!("push", "origin", "main", chdir: @work_repo)

    json = write_release_json(tag: "v5.6")
    out, err, status = run_script(
      "open-pr",
      "--release-json", json,
      "--run-url", "https://github.com/example/repo/actions/runs/99"
    )

    assert status.success?, err
    assert_includes out, "Opened PR: https://github.com/example/repo/pull/200"

    heads = remote_heads
    assert heads.key?("auto/faveod-v5.6"), "remote branch auto/faveod-v5.6 should be pushed"
    first_sha = heads["auto/faveod-v5.6"]

    changed_files = git!("show", "--pretty=format:", "--name-only", first_sha, chdir: @bare_repo).lines(chomp: true).reject(&:empty?).sort
    assert_equal FaveodBumpPR::TARGET_PATHS.sort, changed_files

    pr = read_gh_state["prs"].first
    assert_equal "chore: Bump Faveod/tree-sitter-parsers to v5.6", pr["title"]
    assert_includes pr["body"], "v5.5"
    assert_includes pr["body"], "v5.6"
    assert_includes pr["body"], "https://github.com/Faveod/tree-sitter-parsers/releases/tag/v5.6"
    assert_includes pr["body"], "https://github.com/example/repo/actions/runs/99"
    assert_includes pr["body"], "GITHUB_TOKEN"

    # Re-run from main: open PR exists -> no push, head SHA unchanged, no duplicate PR
    git!("checkout", "main", chdir: @work_repo)
    out2, err2, status2 = run_script("open-pr", "--release-json", json)
    assert status2.success?, err2
    assert_includes out2, "Open PR already exists for auto/faveod-v5.6"
    assert_equal first_sha, remote_heads["auto/faveod-v5.6"]
    assert_equal 1, read_gh_state["prs"].size
  end

  def test_open_pr_does_not_repropose_closed_or_merged_pr
    json = write_release_json(tag: "v5.6")

    # Closed (rejected) PR
    state = read_gh_state
    state["prs"] = [{
      "number" => 150,
      "state" => "CLOSED",
      "url" => "https://github.com/example/repo/pull/150",
      "headRefName" => "auto/faveod-v5.6",
      "isCrossRepository" => false
    }]
    write_gh_state(state)

    out, err, status = run_script("open-pr", "--release-json", json)
    assert status.success?, err
    assert_includes out, "not re-proposing automatically"
    refute remote_heads.key?("auto/faveod-v5.6")

    # Merged PR
    state["prs"][0]["state"] = "MERGED"
    write_gh_state(state)

    _out, err2, status2 = run_script("open-pr", "--release-json", json)
    assert status2.success?, err2
    assert_match(/already merged.*Re-check main/, err2)
    refute remote_heads.key?("auto/faveod-v5.6")
  end

  def test_fresh_shallow_checkouts_recover_from_push_and_pr_failures
    json = write_release_json(tag: "v5.6")
    output = File.join(@tmpdir, "outputs")
    _, err, status = run_script("check", "--release-json", json, "--github-output", output)
    assert status.success?, err
    values = File.readlines(output, chomp: true).to_h { |line| line.split("=", 2) }
    assert_equal "bump", values.fetch("action")
    tag = values.fetch("latest_release")
    branch = "auto/faveod-#{tag}"

    %w[push pr-create recover rerun].each do |stage|
      checkout = File.join(@tmpdir, stage)
      git!("clone", "--depth=1", "--branch", "main", "file://#{@bare_repo}", checkout, chdir: @tmpdir)
      git!("checkout", "--detach", chdir: checkout)
      if stage == "push"
        git!("remote", "set-url", "--push", "origin", File.join(@tmpdir, "missing.git"), chdir: checkout)
      end
      write_gh_state(read_gh_state.merge("create_pr_fail" => stage == "pr-create"))
      before = remote_heads
      _, err, status = run_script("open-pr", "--simulate-tag", tag, "--release-json", json, chdir: checkout)
      if %w[push pr-create].include?(stage)
        refute status.success?
        if stage == "push"
          assert_includes err, "missing.git"
          assert_equal before, remote_heads
          refute read_gh_calls.any? { |args| args.first(2) == %w[pr create] }
        else
          assert_match(/gh pr create failed/, err)
          assert remote_heads.key?(branch)
        end
        assert_empty read_gh_state["prs"]
        _, err, notified = run_script("notify-failure", "--tag", tag, "--current", values.fetch("current_release"),
                                      "--stage", stage, chdir: checkout)
        assert notified.success?, err
      else
        assert status.success?, err
        assert_equal before, remote_heads
        assert_equal [branch], read_gh_state["prs"].map { |pr| pr["headRefName"] }
      end
    end
    state = read_gh_state
    assert_equal [300], state["issues_pages"].flatten.map { |issue| issue["number"] }
    assert_equal [300], state["comments"].map { |comment| comment["number"] }
    assert_includes state["comments"].first["body"], "pr-create"
  end

  def test_open_pr_retries_pr_create_when_remote_branch_tree_matches
    json = write_release_json(tag: "v5.6")
    state = read_gh_state
    state["create_pr_fail"] = true
    write_gh_state(state)

    # First run pushes branch, then fails at gh pr create
    _out, err, status = run_script("open-pr", "--release-json", json)
    refute status.success?
    assert_match(/gh pr create failed/, err)
    first_sha = remote_heads.fetch("auto/faveod-v5.6")

    # Recovery: gh pr create succeeds now; script must keep existing remote SHA without force-pushing
    git!("checkout", "main", chdir: @work_repo)
    state = read_gh_state
    state["create_pr_fail"] = false
    write_gh_state(state)

    out2, err2, status2 = run_script("open-pr", "--release-json", json)
    assert status2.success?, err2
    assert_includes out2, "already matches generated tree; retrying PR creation without pushing"
    assert_includes out2, "Opened PR: https://github.com/example/repo/pull/200"
    assert_equal first_sha, remote_heads["auto/faveod-v5.6"]
  end

  def test_open_pr_refuses_to_overwrite_diverged_remote_branch
    # Push a diverged branch auto/faveod-v5.6 to origin
    git!("checkout", "-b", "auto/faveod-v5.6", chdir: @work_repo)
    File.write(File.join(@work_repo, "README_TEMP.txt"), "diverged\n")
    git!("add", "README_TEMP.txt", chdir: @work_repo)
    git!("commit", "-m", "diverged branch", chdir: @work_repo)
    git!("push", "origin", "auto/faveod-v5.6", chdir: @work_repo)
    diverged_sha = remote_heads.fetch("auto/faveod-v5.6")

    git!("checkout", "main", chdir: @work_repo)
    json = write_release_json(tag: "v5.6")
    _out, err, status = run_script("open-pr", "--release-json", json)

    refute status.success?
    assert_match(/different tree.*refusing to force-push/, err)
    assert_equal diverged_sha, remote_heads["auto/faveod-v5.6"]
    assert_empty read_gh_state["prs"]
  end

  def test_open_pr_recovers_when_pr_create_times_out_after_creating_pr
    json = write_release_json(tag: "v5.6")
    state = read_gh_state
    state["create_pr_race_open"] = true
    write_gh_state(state)

    out, err, status = run_script("open-pr", "--release-json", json)
    assert status.success?, err
    assert_includes out, "PR was already created during race/timeout: https://github.com/example/repo/pull/200"
  end

  def test_open_pr_refuses_dirty_working_tree
    File.write(File.join(@work_repo, "unrelated.txt"), "dirty\n")
    json = write_release_json(tag: "v5.6")
    _out, err, status = run_script("open-pr", "--release-json", json)

    refute status.success?
    assert_match(/Working tree is not clean/, err)
    refute remote_heads.key?("auto/faveod-v5.6")
  end

  # --- notify-failure fallback issue ---

  def test_notify_failure_paginates_skips_prs_and_deduplicates_per_version
    state = read_gh_state
    state["issues_pages"] = [
      [{ "number" => 10, "body" => "<!-- faveod-bump-failure:v5.6 -->", "pull_request" => { "url" => "..." } }],
      [{ "number" => 11, "body" => "<!-- faveod-bump-failure:v5.5 -->" }]
    ]
    write_gh_state(state)

    # First failure for v5.6: ignores PR #10 and v5.5 issue #11, creates new issue #300
    out, err, status = run_script(
      "notify-failure",
      "--tag", "v5.6",
      "--current", "v5.5",
      "--stage", "pr-create",
      "--run-url", "https://github.com/example/repo/actions/runs/500"
    )
    assert status.success?, err
    assert_includes out, "Created failure issue: https://github.com/example/repo/issues/300"

    # Second failure for v5.6: finds existing issue #300 across pages and comments instead of creating a duplicate
    out2, err2, status2 = run_script(
      "notify-failure",
      "--tag", "v5.6",
      "--current", "v5.5",
      "--stage", "pr-create",
      "--run-url", "https://github.com/example/repo/actions/runs/501"
    )
    assert status2.success?, err2
    assert_includes out2, "Updated existing failure issue #300 for v5.6"

    final_state = read_gh_state
    assert_equal 301, final_state["next_issue_number"], "only one issue should be created for v5.6"
    assert_equal 1, final_state["comments"].size
    assert_equal 300, final_state["comments"].first["number"]
    assert_includes final_state["comments"].first["body"], "runs/501"
  end
end
