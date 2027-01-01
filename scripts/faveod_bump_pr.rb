#!/usr/bin/env ruby
# frozen_string_literal: true

# Prototype automation for Faveod/tree-sitter-parsers version bump PRs (#71, #102).
#
# Subcommands:
#   check          Read current version from extconf.rb, validate & compare latest release,
#                  and verify required linux-x64/macos-arm64 tarballs.
#   bump <tag>     Strictly validate and rewrite the 4 non-workflow files (or --dry-run).
#   open-pr        Run check -> PR state lookup -> 4-file bump -> safe non-force push -> PR create.
#   notify-failure Create or update a single version-marked fallback issue (paginated, PRs excluded).

require "fileutils"
require "json"
require "net/http"
require "open3"
require "openssl"
require "optparse"
require "rubygems/version"
require "tmpdir"
require "uri"

module FaveodBumpPR
  TAG_PATTERN = /\Av\d+\.\d+(?:\.\d+)?\z/
  UPSTREAM_REPO = "Faveod/tree-sitter-parsers"
  RELEASE_API_BASE = "https://api.github.com/repos/#{UPSTREAM_REPO}/releases"
  REQUIRED_PLATFORMS = %w[linux-x64 macos-arm64].freeze
  BRANCH_PREFIX = "auto/faveod-"
  BOT_NAME = "github-actions[bot]"
  BOT_EMAIL = "github-actions[bot]@users.noreply.github.com"

  TargetSpec = Struct.new(:path, :label, :pattern, :replacement, keyword_init: true)

  TARGETS = [
    TargetSpec.new(
      path: "ext/textbringer_tree_sitter/extconf.rb",
      label: "FAVEOD_VERSION",
      pattern: /^(FAVEOD_VERSION = ")(v\d+\.\d+(?:\.\d+)?)(")$/,
      replacement: ->(ver) { "\\1#{ver}\\3" }
    ),
    TargetSpec.new(
      path: "scripts/build_parsers.sh",
      label: "FAVEOD_VERSION",
      pattern: /^(FAVEOD_VERSION=")(v\d+\.\d+(?:\.\d+)?)(")$/,
      replacement: ->(ver) { "\\1#{ver}\\3" }
    ),
    TargetSpec.new(
      path: "scripts/download_parsers.sh",
      label: "RELEASE_VERSION",
      pattern: /^(RELEASE_VERSION=")(v\d+\.\d+(?:\.\d+)?)(")$/,
      replacement: ->(ver) { "\\1#{ver}\\3" }
    ),
    TargetSpec.new(
      path: "exe/textbringer-tree-sitter",
      label: "FAVEOD_VERSION",
      pattern: /^(\s*FAVEOD_VERSION = ")(v\d+\.\d+(?:\.\d+)?)(")$/,
      replacement: ->(ver) { "\\1#{ver}\\3" }
    )
  ].freeze

  TARGET_PATHS = TARGETS.map(&:path).freeze

  class Error < StandardError; end

  module_function

  def validate_tag!(tag)
    unless tag.is_a?(String) && TAG_PATTERN.match?(tag)
      raise Error, "Invalid Faveod release tag #{tag.inspect} (expected format: vX.Y or vX.Y.Z)"
    end

    tag
  end

  def parse_version(tag)
    validate_tag!(tag)
    Gem::Version.new(tag.delete_prefix("v"))
  end

  def required_asset_names(tag)
    validate_tag!(tag)
    numeric = tag.delete_prefix("v")
    REQUIRED_PLATFORMS.map { |platform| "tree-sitter-parsers-#{numeric}-#{platform}.tar.gz" }
  end

  def read_target_version(root_dir, spec)
    full_path = File.join(root_dir, spec.path)
    raise Error, "Target file not found: #{spec.path}" unless File.file?(full_path)

    content = File.read(full_path, encoding: "UTF-8")
    matches = []
    content.each_line do |line|
      stripped = line.chomp
      if (match = spec.pattern.match(stripped))
        matches << match[2]
      end
    end

    if matches.empty?
      raise Error, "Expected exactly 1 #{spec.label} assignment in #{spec.path}, found 0"
    elsif matches.size > 1
      raise Error, "Expected exactly 1 #{spec.label} assignment in #{spec.path}, found #{matches.size}"
    end

    [content, matches.first]
  end

  def read_current_version(root_dir)
    _, version = read_target_version(root_dir, TARGETS.first)
    validate_tag!(version)
  end

  def prepare_bump(root_dir, new_version)
    validate_tag!(new_version)
    plan = []

    TARGETS.each do |spec|
      content, old_version = read_target_version(root_dir, spec)
      replaced_count = 0
      new_content = content.lines.map do |line|
        ending = line.end_with?("\r\n") ? "\r\n" : (line.end_with?("\n") ? "\n" : "")
        body = line.chomp
        if spec.pattern.match?(body)
          replaced_count += 1
          "#{body.sub(spec.pattern, spec.replacement.call(new_version))}#{ending}"
        else
          line
        end
      end.join

      unless replaced_count == 1
        raise Error, "Internal error: expected 1 replacement in #{spec.path}, got #{replaced_count}"
      end

      plan << {
        spec: spec,
        old_version: old_version,
        new_version: new_version,
        old_content: content,
        new_content: new_content,
        changed: content != new_content
      }
    end

    plan
  end

  def apply_bump!(root_dir, new_version, dry_run: false)
    plan = prepare_bump(root_dir, new_version)

    unless dry_run
      plan.each do |entry|
        next unless entry[:changed]

        full_path = File.join(root_dir, entry[:spec].path)
        File.write(full_path, entry[:new_content], encoding: "UTF-8")
      end

      verify_all_versions!(root_dir, new_version)
    end

    plan
  end

  def verify_all_versions!(root_dir, expected_version)
    validate_tag!(expected_version)
    TARGETS.each do |spec|
      _, actual = read_target_version(root_dir, spec)
      unless actual == expected_version
        raise Error, "Post-bump verification failed for #{spec.path}: expected #{expected_version}, got #{actual}"
      end
    end
  end

  def unified_diff_for_plan(plan)
    diffs = []
    Dir.mktmpdir("faveod-bump-diff") do |tmpdir|
      plan.each_with_index do |entry, idx|
        next unless entry[:changed]

        old_file = File.join(tmpdir, "old_#{idx}")
        new_file = File.join(tmpdir, "new_#{idx}")
        File.write(old_file, entry[:old_content], encoding: "UTF-8")
        File.write(new_file, entry[:new_content], encoding: "UTF-8")

        out, _err, status = Open3.capture3(
          "diff", "-u",
          "--label", "a/#{entry[:spec].path}",
          "--label", "b/#{entry[:spec].path}",
          old_file, new_file
        )
        # diff exits 1 when differences exist
        raise Error, "Failed to compute diff for #{entry[:spec].path}" if status.exitstatus && status.exitstatus > 1

        diffs << out unless out.empty?
      end
    end
    diffs.join
  end

  def fetch_release_json(simulate_tag: nil, release_json_path: nil, token: ENV["GH_TOKEN"] || ENV["GITHUB_TOKEN"])
    if release_json_path && !release_json_path.empty?
      raise Error, "Release JSON file not found: #{release_json_path}" unless File.file?(release_json_path)

      return parse_release_json(File.read(release_json_path, encoding: "UTF-8"))
    end

    url = if simulate_tag && !simulate_tag.empty?
            validate_tag!(simulate_tag)
            "#{RELEASE_API_BASE}/tags/#{simulate_tag}"
          else
            "#{RELEASE_API_BASE}/latest"
          end

    uri = URI.parse(url)
    response = http_get_with_redirects(uri, token: token)
    unless response.is_a?(Net::HTTPSuccess)
      raise Error, "Failed to fetch Faveod release metadata from #{url}: HTTP #{response.code}"
    end

    parse_release_json(response.body)
  rescue SocketError, IOError, Timeout::Error, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, OpenSSL::SSL::SSLError => e
    raise Error, "Failed to fetch Faveod release metadata: #{e.class}: #{e.message}"
  end

  def http_get_with_redirects(uri, token: nil, limit: 5)
    raise Error, "Too many HTTP redirects while fetching release metadata" if limit <= 0

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = (uri.scheme == "https")
    http.open_timeout = 10
    http.read_timeout = 20

    request = Net::HTTP::Get.new(uri.request_uri)
    request["Accept"] = "application/vnd.github+json"
    request["User-Agent"] = "textbringer-tree-sitter-faveod-bump"
    request["Authorization"] = "Bearer #{token}" if token && !token.empty?

    response = http.request(request)
    if response.is_a?(Net::HTTPRedirection) && response["location"]
      next_uri = URI.join(uri.to_s, response["location"])
      return http_get_with_redirects(next_uri, token: token, limit: limit - 1)
    end

    response
  end

  def parse_release_json(raw)
    data = JSON.parse(raw)
    raise Error, "Release metadata JSON must be an object" unless data.is_a?(Hash)

    data
  rescue JSON::ParserError => e
    raise Error, "Invalid release metadata JSON: #{e.message}"
  end

  def verify_release_assets!(release_data, tag)
    expected = required_asset_names(tag)
    assets = release_data["assets"]
    raise Error, "Release metadata for #{tag} is missing assets array" unless assets.is_a?(Array)

    available = assets.filter_map { |asset| asset["name"] if asset.is_a?(Hash) }
    missing = expected - available
    unless missing.empty?
      raise Error, "Release #{tag} is missing required asset(s): #{missing.join(', ')}"
    end

    expected
  end

  def check_release(root_dir:, release_json_path: nil, simulate_tag: nil, skip_asset_check: false)
    current = read_current_version(root_dir)
    release_data = if simulate_tag && !simulate_tag.empty? && skip_asset_check && !release_json_path
                     validate_tag!(simulate_tag)
                     {
                       "tag_name" => simulate_tag,
                       "html_url" => "https://github.com/#{UPSTREAM_REPO}/releases/tag/#{simulate_tag}",
                       "assets" => required_asset_names(simulate_tag).map { |name| { "name" => name } }
                     }
                   else
                     fetch_release_json(simulate_tag: simulate_tag, release_json_path: release_json_path)
                   end

    latest = validate_tag!(release_data["tag_name"])
    if simulate_tag && !simulate_tag.empty? && latest != simulate_tag
      raise Error, "Release metadata tag_name #{latest.inspect} does not match --simulate-tag #{simulate_tag.inspect}"
    end

    cmp = parse_version(latest) <=> parse_version(current)
    result = {
      current_version: current,
      latest_version: latest,
      release_url: release_data["html_url"] || "https://github.com/#{UPSTREAM_REPO}/releases/tag/#{latest}",
      verified_assets: []
    }

    if cmp.zero?
      result.merge(action: "noop", new_release: false)
    elsif cmp.negative?
      result.merge(action: "older", new_release: false)
    else
      assets = skip_asset_check ? [] : verify_release_assets!(release_data, latest)
      result.merge(action: "bump", new_release: true, verified_assets: assets)
    end
  end

  def run_cmd(*args, chdir:, env: {})
    Open3.capture3(env, *args, chdir: chdir)
  end

  def run_cmd!(*args, chdir:, env: {})
    out, err, status = run_cmd(*args, chdir: chdir, env: env)
    unless status.success?
      raise Error, "Command failed (#{args.first}): #{err.strip.empty? ? out.strip : err.strip}"
    end

    out
  end

  def find_existing_prs(root_dir:, branch:, base:)
    out = run_cmd!(
      "gh", "pr", "list",
      "--base", base,
      "--head", branch,
      "--state", "all",
      "--limit", "100",
      "--json", "number,state,url,headRefName,isCrossRepository",
      chdir: root_dir
    )
    prs = JSON.parse(out)
    raise Error, "Unexpected gh pr list JSON" unless prs.is_a?(Array)

    prs.select do |pr|
      pr.is_a?(Hash) && !pr["isCrossRepository"] && pr["headRefName"] == branch
    end
  rescue JSON::ParserError => e
    raise Error, "Failed to parse gh pr list output: #{e.message}"
  end

  def classify_existing_pr(prs)
    return nil if prs.empty?

    if (open_pr = prs.find { |pr| pr["state"].to_s.upcase == "OPEN" })
      return [:open, open_pr]
    end
    if (merged_pr = prs.find { |pr| pr["state"].to_s.upcase == "MERGED" })
      return [:merged, merged_pr]
    end

    [:closed, prs.first]
  end

  def remote_branch_sha(root_dir:, branch:)
    out = run_cmd!("git", "ls-remote", "--heads", "origin", "refs/heads/#{branch}", chdir: root_dir)
    line = out.lines.first
    return nil unless line

    line.split(/\s+/).first
  end

  def build_pr_title(latest)
    "chore: Bump #{UPSTREAM_REPO} to #{latest}"
  end

  def build_pr_body(current:, latest:, release_url:, verified_assets:, run_url:)
    lines = []
    lines << "## Summary"
    lines << ""
    lines << "Automated update of [#{UPSTREAM_REPO}](#{release_url}) from `#{current}` to `#{latest}`."
    lines << ""
    lines << "- **Current version (`extconf.rb`)**: `#{current}`"
    lines << "- **Latest version**: `#{latest}`"
    lines << "- **Upstream release**: #{release_url}"
    unless verified_assets.empty?
      lines << "- **Verified assets**: #{verified_assets.map { |a| "`#{a}`" }.join(', ')}"
    end
    lines << "- **Workflow run**: #{run_url}" if run_url && !run_url.empty?
    lines << ""
    lines << "## Updated files"
    lines << ""
    TARGET_PATHS.each { |path| lines << "- `#{path}`" }
    lines << ""
    lines << "`.github/workflows/sync-upstream.yml` is intentionally excluded so `GITHUB_TOKEN` can push this branch without workflow permission."
    lines << ""
    lines << "## Review & CI"
    lines << ""
    lines << "PRs created with the default `GITHUB_TOKEN` do not trigger GitHub Actions automatically."
    lines << "A maintainer with write access should trigger CI before merging (for example, close and reopen the PR or push a review commit), and confirm the candidate Ruby parser loads and parses cleanly."
    lines.join("\n")
  end

  def default_run_url(env = ENV)
    server = env["GITHUB_SERVER_URL"]
    repo = env["GITHUB_REPOSITORY"]
    run_id = env["GITHUB_RUN_ID"]
    return nil unless server && !server.empty? && repo && !repo.empty? && run_id && !run_id.empty?

    "#{server}/#{repo}/actions/runs/#{run_id}"
  end

  def open_bump_pr(root_dir:, base: "main", dry_run: false, release_json_path: nil,
                   simulate_tag: nil, skip_asset_check: false, run_url: default_run_url,
                   out: $stdout, err: $stderr)
    check = check_release(
      root_dir: root_dir,
      release_json_path: release_json_path,
      simulate_tag: simulate_tag,
      skip_asset_check: skip_asset_check
    )

    if check[:action] == "noop"
      out.puts "Already up to date (#{check[:current_version]})."
      return { status: :up_to_date, check: check }
    end

    if check[:action] == "older"
      err.puts "Warning: upstream release #{check[:latest_version]} is older than current #{check[:current_version]}; skipping."
      return { status: :older, check: check }
    end

    latest = check[:latest_version]
    current = check[:current_version]
    branch = "#{BRANCH_PREFIX}#{latest}"

    prs = find_existing_prs(root_dir: root_dir, branch: branch, base: base)
    if (classified = classify_existing_pr(prs))
      state, pr = classified
      case state
      when :open
        out.puts "Open PR already exists for #{branch}: #{pr['url']}"
        return { status: :pr_exists_open, branch: branch, pr: pr, check: check }
      when :merged
        err.puts "Warning: PR for #{branch} was already merged (#{pr['url']}), but #{TARGETS.first.path} is still #{current}. Re-check #{base}."
        return { status: :pr_exists_merged, branch: branch, pr: pr, check: check }
      when :closed
        out.puts "Closed PR already exists for #{branch} (#{pr['url']}); not re-proposing automatically."
        return { status: :pr_exists_closed, branch: branch, pr: pr, check: check }
      end
    end

    plan = prepare_bump(root_dir, latest)
    changed_entries = plan.select { |entry| entry[:changed] }
    if changed_entries.empty?
      out.puts "No file changes required for #{latest}."
      return { status: :empty_diff, branch: branch, check: check }
    end

    title = build_pr_title(latest)
    body = build_pr_body(
      current: current,
      latest: latest,
      release_url: check[:release_url],
      verified_assets: check[:verified_assets],
      run_url: run_url
    )
    remote_sha = remote_branch_sha(root_dir: root_dir, branch: branch)

    if dry_run
      diff = unified_diff_for_plan(plan)
      out.puts "=== Dry Run: Faveod Bump PR ==="
      out.puts "Current version: #{current}"
      out.puts "Target version:  #{latest}"
      out.puts "Base branch:     #{base}"
      out.puts "Head branch:     #{branch}"
      out.puts "Remote branch:   #{remote_sha ? "exists (#{remote_sha})" : 'absent (would push without --force)'}"
      out.puts "Verified assets: #{check[:verified_assets].empty? ? '(skipped)' : check[:verified_assets].join(', ')}"
      out.puts "Changed files (#{changed_entries.size}):"
      changed_entries.each do |entry|
        out.puts "  - #{entry[:spec].path}: #{entry[:old_version]} -> #{entry[:new_version]}"
      end
      out.puts ""
      out.puts "--- Diff ---"
      out.puts diff
      out.puts "--- PR Title ---"
      out.puts title
      out.puts "--- PR Body ---"
      out.puts body
      out.puts "Dry run: no files modified, no commit/push/PR created."
      return {
        status: :dry_run,
        branch: branch,
        title: title,
        body: body,
        diff: diff,
        changed_files: changed_entries.map { |e| e[:spec].path },
        check: check
      }
    end

    dirty = run_cmd!("git", "status", "--porcelain", chdir: root_dir)
    unless dirty.strip.empty?
      raise Error, "Working tree is not clean before creating bump branch:\n#{dirty}"
    end

    run_cmd!("git", "checkout", "-B", branch, chdir: root_dir)
    apply_bump!(root_dir, latest, dry_run: false)

    modified = run_cmd!("git", "diff", "--name-only", chdir: root_dir).lines(chomp: true)
    staged_pre = run_cmd!("git", "diff", "--cached", "--name-only", chdir: root_dir).lines(chomp: true)
    untracked = run_cmd!("git", "ls-files", "--others", "--exclude-standard", chdir: root_dir).lines(chomp: true)
    dirty_paths = (modified + staged_pre + untracked).uniq
    unexpected = dirty_paths - TARGET_PATHS
    unless unexpected.empty?
      raise Error, "Unexpected modified/untracked files outside target 4 paths: #{unexpected.join(', ')}"
    end

    run_cmd!("git", "add", "--", *TARGET_PATHS, chdir: root_dir)
    staged = run_cmd!("git", "diff", "--cached", "--name-only", chdir: root_dir).lines(chomp: true)
    if staged.empty?
      out.puts "No staged diff for #{latest}."
      return { status: :empty_diff, branch: branch, check: check }
    end

    unexpected_staged = staged - TARGET_PATHS
    unless unexpected_staged.empty?
      raise Error, "Refusing to commit non-target paths: #{unexpected_staged.join(', ')}"
    end

    run_cmd!(
      "git",
      "-c", "user.name=#{BOT_NAME}",
      "-c", "user.email=#{BOT_EMAIL}",
      "commit", "-m", title,
      chdir: root_dir
    )

    if remote_sha
      run_cmd!("git", "fetch", "--depth", "1", "origin", "refs/heads/#{branch}", chdir: root_dir)
      remote_tree = run_cmd!("git", "rev-parse", "FETCH_HEAD^{tree}", chdir: root_dir).strip
      local_tree = run_cmd!("git", "rev-parse", "HEAD^{tree}", chdir: root_dir).strip

      unless remote_tree == local_tree
        raise Error, "Remote branch #{branch} (#{remote_sha}) has a different tree (#{remote_tree} != #{local_tree}); refusing to force-push."
      end

      out.puts "Remote branch #{branch} already matches generated tree; retrying PR creation without pushing."
      pushed = false
    else
      run_cmd!("git", "push", "origin", "HEAD:refs/heads/#{branch}", chdir: root_dir)
      pushed = true
    end

    pr_out, pr_err, pr_status = run_cmd(
      "gh", "pr", "create",
      "--base", base,
      "--head", branch,
      "--title", title,
      "--body", body,
      chdir: root_dir
    )

    if pr_status.success?
      pr_url = pr_out.strip
      out.puts "Opened PR: #{pr_url}"
      return {
        status: pushed ? :created : :retried_pr_create,
        branch: branch,
        pr_url: pr_url,
        pushed: pushed,
        check: check
      }
    end

    # Re-query PRs in case creation raced or timed out after succeeding on GitHub
    refreshed = find_existing_prs(root_dir: root_dir, branch: branch, base: base)
    if (open_pr = refreshed.find { |pr| pr["state"].to_s.upcase == "OPEN" })
      out.puts "PR was already created during race/timeout: #{open_pr['url']}"
      return {
        status: :recovered_open_pr,
        branch: branch,
        pr_url: open_pr["url"],
        pushed: pushed,
        check: check
      }
    end

    raise Error, "gh pr create failed: #{pr_err.strip.empty? ? pr_out.strip : pr_err.strip}"
  end

  def failure_marker(tag)
    validate_tag!(tag)
    "<!-- faveod-bump-failure:#{tag} -->"
  end

  def parse_paginated_json_arrays(raw)
    return [] if raw.strip.empty?

    parsed = JSON.parse(raw)
    return parsed if parsed.is_a?(Array)

    raise Error, "Expected JSON array from gh api"
  rescue JSON::ParserError
    # gh api --paginate concatenates JSON arrays like `[...][...]`
    items = []
    decoder = raw.strip
    pos = 0
    while pos < decoder.length
      pos += 1 while pos < decoder.length && decoder[pos].match?(/\s/)
      break if pos >= decoder.length

      depth = 0
      in_string = false
      escaped = false
      start = pos
      while pos < decoder.length
        ch = decoder[pos]
        if in_string
          if escaped
            escaped = false
          elsif ch == "\\"
            escaped = true
          elsif ch == '"'
            in_string = false
          end
        else
          case ch
          when '"'
            in_string = true
          when "["
            depth += 1
          when "]"
            depth -= 1
            if depth.zero?
              pos += 1
              break
            end
          end
        end
        pos += 1
      end
      chunk = JSON.parse(decoder[start...pos])
      raise Error, "Expected JSON array chunk from gh api --paginate" unless chunk.is_a?(Array)

      items.concat(chunk)
    end
    items
  rescue JSON::ParserError => e
    raise Error, "Failed to parse paginated JSON from gh api: #{e.message}"
  end

  def notify_failure(root_dir:, tag:, current: nil, stage: "bump-and-pr", repo: ENV["GITHUB_REPOSITORY"],
                     run_url: default_run_url, dry_run: false, out: $stdout)
    validate_tag!(tag)
    validate_tag!(current) if current && !current.empty?

    marker = failure_marker(tag)
    endpoint = if repo && !repo.empty?
                 "repos/#{repo}/issues?state=open&labels=upstream-sync&per_page=100"
               else
                 "repos/{owner}/{repo}/issues?state=open&labels=upstream-sync&per_page=100"
               end

    raw = run_cmd!("gh", "api", "--paginate", endpoint, chdir: root_dir)
    issues = parse_paginated_json_arrays(raw).reject { |item| item.is_a?(Hash) && item.key?("pull_request") }
    existing = issues.find { |issue| issue["body"].to_s.include?(marker) }

    release_url = "https://github.com/#{UPSTREAM_REPO}/releases/tag/#{tag}"
    title = "[Auto] New #{UPSTREAM_REPO} release: #{tag}"
    detail_lines = [
      "- **Failed stage**: `#{stage}`",
      ("- **Current version**: `#{current}`" if current && !current.empty?),
      "- **Latest version**: `#{tag}`",
      "- **Upstream release**: #{release_url}",
      ("- **Workflow run**: #{run_url}" if run_url && !run_url.empty?)
    ].compact

    if existing
      comment_body = [
        "## Retry Failure Update (#{tag})",
        "",
        "Automated Faveod bump PR still failed.",
        "",
        *detail_lines
      ].join("\n")

      if dry_run
        out.puts "Dry run: would comment on existing issue ##{existing['number']} for #{tag}"
        return { status: :dry_run_update, issue_number: existing["number"], marker: marker }
      end

      repo_args = repo && !repo.empty? ? ["--repo", repo] : []
      run_cmd!("gh", "issue", "comment", existing["number"].to_s, *repo_args, "--body", comment_body, chdir: root_dir)
      out.puts "Updated existing failure issue ##{existing['number']} for #{tag}"
      { status: :updated_issue, issue_number: existing["number"], marker: marker }
    else
      issue_body = [
        marker,
        "## New Parser Release Available (Automated PR Failed)",
        "",
        "A new release of [#{UPSTREAM_REPO}](#{release_url}) was detected, but the automated PR creation failed.",
        "",
        *detail_lines,
        "",
        "## Recovery",
        "",
        "1. Inspect the workflow run log above.",
        "2. Re-run the workflow after resolving the failure (or run `ruby scripts/faveod_bump_pr.rb open-pr --dry-run` locally)."
      ].join("\n")

      if dry_run
        out.puts "Dry run: would create issue #{title.inspect} with marker #{marker}"
        return { status: :dry_run_create, title: title, marker: marker }
      end

      repo_args = repo && !repo.empty? ? ["--repo", repo] : []
      created = run_cmd!(
        "gh", "issue", "create",
        *repo_args,
        "--title", title,
        "--body", issue_body,
        "--label", "upstream-sync",
        "--label", "dependencies",
        chdir: root_dir
      ).strip
      out.puts "Created failure issue: #{created}"
      { status: :created_issue, issue_url: created, marker: marker }
    end
  end

  def write_github_output(path, hash)
    return unless path && !path.empty?

    File.open(path, "a", encoding: "UTF-8") do |file|
      hash.each do |key, value|
        str = value.to_s
        raise Error, "Refusing to write multiline output for #{key}" if str.include?("\n") || str.include?("\r")

        file.puts("#{key}=#{str}")
      end
    end
  end

  def main(argv, root_dir: Dir.pwd, out: $stdout, err: $stderr)
    command = argv.shift
    case command
    when "check"
      opts = { release_json: ENV["FAVEOD_RELEASE_JSON"], simulate_tag: nil, skip_asset_check: false,
               github_output: nil, json: false }
      OptionParser.new do |o|
        o.banner = "Usage: faveod_bump_pr.rb check [options]"
        o.on("--release-json PATH", "Read Faveod release metadata from local JSON file") { |v| opts[:release_json] = v }
        o.on("--simulate-tag TAG", "Check a specific tag instead of releases/latest") { |v| opts[:simulate_tag] = v }
        o.on("--skip-asset-check", "Skip release asset verification (synthetic tag tests only)") { opts[:skip_asset_check] = true }
        o.on("--github-output PATH", "Append key=value outputs to a GitHub Actions output file") { |v| opts[:github_output] = v }
        o.on("--json", "Print result as JSON") { opts[:json] = true }
      end.parse!(argv)

      result = check_release(
        root_dir: root_dir,
        release_json_path: opts[:release_json],
        simulate_tag: opts[:simulate_tag],
        skip_asset_check: opts[:skip_asset_check]
      )

      if result[:action] == "older"
        err.puts "Warning: upstream release #{result[:latest_version]} is older than current #{result[:current_version]}"
      end

      write_github_output(opts[:github_output], {
        "current_release" => result[:current_version],
        "latest_release" => result[:latest_version],
        "new_release" => result[:new_release],
        "action" => result[:action]
      })

      if opts[:json]
        out.puts JSON.pretty_generate(result)
      else
        out.puts "current_release=#{result[:current_version]}"
        out.puts "latest_release=#{result[:latest_version]}"
        out.puts "new_release=#{result[:new_release]}"
        out.puts "action=#{result[:action]}"
      end
      0
    when "bump"
      dry_run = false
      OptionParser.new do |o|
        o.banner = "Usage: faveod_bump_pr.rb bump <version> [--dry-run]"
        o.on("--dry-run", "Show planned diff without writing files") { dry_run = true }
      end.parse!(argv)

      new_version = argv.shift
      raise Error, "Usage: faveod_bump_pr.rb bump <version> [--dry-run]" unless new_version

      plan = apply_bump!(root_dir, new_version, dry_run: dry_run)
      if dry_run
        diff = unified_diff_for_plan(plan)
        out.puts(diff.empty? ? "No changes (already at #{new_version})." : diff)
      else
        out.puts "Bumped #{UPSTREAM_REPO} version to #{new_version} in: #{TARGET_PATHS.join(' ')}"
      end
      0
    when "open-pr"
      opts = {
        base: ENV["BASE_BRANCH"] || "main",
        dry_run: ENV["DRY_RUN"] == "true",
        release_json: ENV["FAVEOD_RELEASE_JSON"],
        simulate_tag: nil,
        skip_asset_check: false,
        run_url: default_run_url
      }
      OptionParser.new do |o|
        o.banner = "Usage: faveod_bump_pr.rb open-pr [options]"
        o.on("--base BRANCH", "Base branch for PR (default: main)") { |v| opts[:base] = v }
        o.on("--dry-run", "Print diff and PR preview without modifying repo or calling push/PR create") { opts[:dry_run] = true }
        o.on("--release-json PATH", "Read Faveod release metadata from local JSON file") { |v| opts[:release_json] = v }
        o.on("--simulate-tag TAG", "Simulate bump to TAG") { |v| opts[:simulate_tag] = v }
        o.on("--skip-asset-check", "Skip asset check when simulating synthetic tags") { opts[:skip_asset_check] = true }
        o.on("--run-url URL", "Workflow run URL to embed in PR body") { |v| opts[:run_url] = v }
      end.parse!(argv)

      open_bump_pr(
        root_dir: root_dir,
        base: opts[:base],
        dry_run: opts[:dry_run],
        release_json_path: opts[:release_json],
        simulate_tag: opts[:simulate_tag],
        skip_asset_check: opts[:skip_asset_check],
        run_url: opts[:run_url],
        out: out,
        err: err
      )
      0
    when "notify-failure"
      opts = { tag: nil, current: nil, stage: "bump-and-pr", repo: ENV["GITHUB_REPOSITORY"],
               run_url: default_run_url, dry_run: ENV["DRY_RUN"] == "true" }
      OptionParser.new do |o|
        o.banner = "Usage: faveod_bump_pr.rb notify-failure --tag TAG [options]"
        o.on("--tag TAG", "Target release tag that failed") { |v| opts[:tag] = v }
        o.on("--current TAG", "Current release tag") { |v| opts[:current] = v }
        o.on("--stage NAME", "Failed stage name") { |v| opts[:stage] = v }
        o.on("--repo OWNER/REPO", "Repository slug for gh api") { |v| opts[:repo] = v }
        o.on("--run-url URL", "Workflow run URL") { |v| opts[:run_url] = v }
        o.on("--dry-run", "Show planned issue action without calling gh issue create/comment") { opts[:dry_run] = true }
      end.parse!(argv)

      raise Error, "--tag is required" unless opts[:tag]

      notify_failure(
        root_dir: root_dir,
        tag: opts[:tag],
        current: opts[:current],
        stage: opts[:stage],
        repo: opts[:repo],
        run_url: opts[:run_url],
        dry_run: opts[:dry_run],
        out: out
      )
      0
    else
      err.puts "Usage: #{File.basename($PROGRAM_NAME)} <check|bump|open-pr|notify-failure> [options]"
      1
    end
  rescue Error, OptionParser::ParseError => e
    err.puts "Error: #{e.message}"
    1
  end
end

exit(FaveodBumpPR.main(ARGV.dup)) if $PROGRAM_NAME == __FILE__
