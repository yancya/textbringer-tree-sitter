# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require "fileutils"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require_relative "support/unbundled_env"

load File.expand_path("../exe/textbringer-tree-sitter", __dir__)

# Faveod/tree-sitter-parsers only publishes macos-arm64 and linux-x64 tarballs.
# On every other platform the Faveod-sourced parsers are built from the sources
# Faveod pins in its parsers.toml release asset.
class TestFaveodSourceFallback < Minitest::Test
  include UnbundledEnv

  CLI = TextbringerTreeSitterCLI
  Platform = Textbringer::TreeSitter::Platform
  EXTCONF = File.expand_path("../ext/textbringer_tree_sitter/extconf.rb", __dir__)

  PARSERS_TOML = <<~TOML
    [parsers]
    ada               = { from = "https://github.com/briot/tree-sitter-ada/"           , ref = "6b58259a08b1a22ba0247a7ce30be384db618da6" }
    bash              = "0.23.3"
    c-sharp           = { from = "https://github.com/stackmystack/tree-sitter-c-sharp" , ref = "7ae57acf1b2da1d248dae4c684df70d1aecf7b45" }
    json              = "v0.24.8"

    [tree-sitter]
    version = "0.26.5"
  TOML

  def setup
    @temp_home = Dir.mktmpdir
    @original_home = ENV["HOME"]
    ENV["HOME"] = @temp_home
    @original_no_download = ENV.delete("TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD")
    @original_rbconfig = RbConfig::CONFIG.slice("host_os", "host_cpu")
  end

  def teardown
    ENV["HOME"] = @original_home
    ENV["TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD"] = @original_no_download
    @original_rbconfig.each { |key, value| RbConfig::CONFIG[key] = value }
    FileUtils.rm_rf(@temp_home)
  end

  def fake_platform(host_os, host_cpu)
    RbConfig::CONFIG["host_os"] = host_os
    RbConfig::CONFIG["host_cpu"] = host_cpu
  end

  def capture_stdout
    original = $stdout
    $stdout = StringIO.new
    result = yield
    [result, $stdout.string]
  ensure
    $stdout = original
  end

  # Any attempt to download a prebuilt tarball fails the test
  def forbid_downloads(&block)
    URI.stub(:open, ->(*) { flunk "must not download on a platform without a prebuilt" }, &block)
  end

  def git(dir, *args)
    out, status = Open3.capture2e("git", "-C", dir, *args)
    assert status.success?, "git #{args.join(' ')} failed: #{out}"
    out
  end

  # A local git repository shaped like a grammar repository (src/parser.c)
  def create_grammar_repo(name, subdir: nil)
    repo = File.join(@temp_home, "tree-sitter-#{name}")
    src = File.join(*[repo, subdir, "src"].compact)
    FileUtils.mkdir_p(src)
    File.write(File.join(src, "parser.c"), "int tree_sitter_#{name}(void) { return 0; }\n")
    git(repo, "init", "-q")
    git(repo, "add", ".")
    git(repo, "-c", "user.name=test", "-c", "user.email=test@example.com",
        "commit", "-q", "-m", "grammar")
    git(repo, "tag", "v1.0.0")
    repo
  end

  # --- Platform ---

  def test_prebuilt_exists_only_for_the_platforms_faveod_publishes
    assert Platform.faveod_prebuilt?("macos-arm64")
    assert Platform.faveod_prebuilt?("linux-x64")
    refute Platform.faveod_prebuilt?("linux-arm64")
    refute Platform.faveod_prebuilt?("macos-x64")
    refute Platform.faveod_prebuilt?("unknown-unknown")
  end

  def test_prebuilt_check_defaults_to_the_current_platform
    fake_platform("linux-gnu", "aarch64")
    refute Platform.faveod_prebuilt?

    fake_platform("linux-gnu", "x86_64")
    assert Platform.faveod_prebuilt?
  end

  # --- parsers.toml ---

  def test_parses_version_pins_as_tree_sitter_org_tags
    pins = CLI.parse_faveod_pins(PARSERS_TOML)

    assert_equal({ repo: "https://github.com/tree-sitter/tree-sitter-bash", ref: "v0.23.3" },
                 pins["bash"])
    assert_equal "v0.24.8", pins["json"][:ref]
  end

  def test_parses_from_and_ref_pins
    pins = CLI.parse_faveod_pins(PARSERS_TOML)

    assert_equal({ repo: "https://github.com/stackmystack/tree-sitter-c-sharp",
                   ref: "7ae57acf1b2da1d248dae4c684df70d1aecf7b45" },
                 pins["c-sharp"])
    assert_equal "https://github.com/briot/tree-sitter-ada", pins["ada"][:repo]
  end

  def test_ignores_keys_outside_the_parsers_table
    pins = CLI.parse_faveod_pins(PARSERS_TOML)

    refute pins.key?("version")
    assert_equal %w[ada bash c-sharp json], pins.keys.sort
  end

  # --- build from pinned source ---

  def test_builds_a_parser_from_a_pinned_tag
    fake_platform("linux-gnu", "aarch64")
    repo = create_grammar_repo("fake")

    result, = capture_stdout do
      CLI.build_faveod_parser_from_source("fake", { repo: repo, ref: "v1.0.0" })
    end

    assert result
    assert File.size?(File.join(CLI.parser_dir, "libtree-sitter-fake.so"))
    assert_match(%r{/linux-arm64\z}, CLI.parser_dir)
  end

  def test_builds_a_parser_from_a_pinned_commit
    fake_platform("linux-gnu", "aarch64")
    repo = create_grammar_repo("fake")
    sha = git(repo, "rev-parse", "HEAD").strip

    result, = capture_stdout do
      CLI.build_faveod_parser_from_source("fake", { repo: repo, ref: sha })
    end

    assert result
    assert File.size?(File.join(CLI.parser_dir, "libtree-sitter-fake.so"))
  end

  def test_builds_php_from_its_subdirectory
    fake_platform("linux-gnu", "aarch64")
    repo = create_grammar_repo("php", subdir: "php")

    result, = capture_stdout do
      CLI.build_faveod_parser_from_source("php", { repo: repo, ref: "v1.0.0" })
    end

    assert result
    assert File.size?(File.join(CLI.parser_dir, "libtree-sitter-php.so"))
  end

  def test_source_build_installs_under_the_name_the_editor_loads
    fake_platform("linux-gnu", "aarch64")
    repo = create_grammar_repo("c_sharp")

    capture_stdout do
      CLI.build_faveod_parser_from_source("c-sharp", { repo: repo, ref: "v1.0.0" })
    end

    assert File.size?(File.join(CLI.parser_dir, "libtree-sitter-csharp.so"))
  end

  def test_source_build_reports_a_ref_that_cannot_be_fetched
    fake_platform("linux-gnu", "aarch64")
    repo = create_grammar_repo("fake")

    result, out = capture_stdout do
      CLI.build_faveod_parser_from_source("fake", { repo: repo, ref: "v9.9.9" })
    end

    refute result
    assert_match(/v9\.9\.9/, out)
    refute File.exist?(File.join(CLI.parser_dir, "libtree-sitter-fake.so"))
  end

  def test_source_build_reports_a_compile_failure_and_leaves_no_file
    fake_platform("linux-gnu", "aarch64")
    repo = create_grammar_repo("fake")
    File.write(File.join(repo, "src", "parser.c"), "this is not C\n")
    git(repo, "-c", "user.name=test", "-c", "user.email=test@example.com",
        "commit", "-q", "-am", "break")
    git(repo, "tag", "v2.0.0")

    result, out = capture_stdout do
      CLI.build_faveod_parser_from_source("fake", { repo: repo, ref: "v2.0.0" })
    end

    refute result
    assert_match(/Build failed/, out)
    refute File.exist?(File.join(CLI.parser_dir, "libtree-sitter-fake.so"))
  end

  # --- get <lang> ---

  def test_get_builds_from_source_when_the_platform_has_no_prebuilt
    fake_platform("linux-gnu", "aarch64")
    repo = create_grammar_repo("json")
    pins = { "json" => { repo: repo, ref: "v1.0.0" } }

    result, out = forbid_downloads do
      CLI.stub(:fetch_faveod_pins, pins) do
        capture_stdout { CLI.download_faveod_parser("json") }
      end
    end

    assert result
    assert_match(/no prebuilt parsers for linux-arm64/i, out)
    assert File.size?(File.join(CLI.parser_dir, "libtree-sitter-json.so"))
  end

  def test_get_fails_with_guidance_when_the_pins_cannot_be_fetched
    fake_platform("linux-gnu", "aarch64")

    requested = []
    open_stub = lambda do |url, *|
      requested << url
      raise OpenURI::HTTPError.new("404 Not Found", StringIO.new)
    end

    result, out = URI.stub(:open, open_stub) do
      capture_stdout { CLI.download_faveod_parser("json") }
    end

    refute result
    assert_equal [CLI.faveod_pins_url], requested
    assert_match(/Failed to read Faveod's parsers\.toml: 404 Not Found/, out)
    refute File.exist?(File.join(CLI.parser_dir, "libtree-sitter-json.so"))
  end

  def test_get_fails_for_a_parser_faveod_does_not_pin
    fake_platform("linux-gnu", "aarch64")

    result, out = capture_stdout { CLI.build_faveod_parser_from_source("haml", nil) }

    refute result
    assert_match(/haml: Error: not listed in Faveod's parsers\.toml/, out)
  end

  def test_get_still_downloads_the_prebuilt_on_a_supported_platform
    fake_platform("linux-gnu", "x86_64")
    requested = []
    open_stub = lambda do |url, *|
      requested << url
      raise OpenURI::HTTPError.new("404 Not Found", StringIO.new)
    end

    result, = URI.stub(:open, open_stub) do
      CLI.stub(:fetch_faveod_pins, -> { flunk "must not build from source" }) do
        capture_stdout { CLI.download_faveod_parser("json") }
      end
    end

    refute result
    assert_equal 1, requested.size
    assert_match(/linux-x64\.tar\.gz\z/, requested.first)
  end

  def test_get_respects_the_no_download_opt_out_without_a_prebuilt
    fake_platform("linux-gnu", "aarch64")
    ENV["TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD"] = "1"

    result, out = forbid_downloads do
      CLI.stub(:fetch_faveod_pins, -> { flunk "must not fetch pins" }) do
        capture_stdout { CLI.download_faveod_parser("json") }
      end
    end

    refute result
    assert_match(/downloads are disabled/, out)
  ensure
    ENV.delete("TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD")
  end

  # --- get-all ---

  def test_get_all_builds_every_faveod_parser_from_source
    fake_platform("linux-gnu", "aarch64")
    built = []
    pins = CLI::FAVEOD_PARSERS.to_h { |lang| [lang, { repo: "unused", ref: "unused" }] }
    build_stub = lambda do |lang, _pin|
      built << lang
      true
    end

    result, out = forbid_downloads do
      CLI.stub(:fetch_faveod_pins, pins) do
        CLI.stub(:build_faveod_parser_from_source, build_stub) do
          capture_stdout { CLI.get_all }
        end
      end
    end

    assert result
    assert_equal CLI::FAVEOD_PARSERS.sort, built.sort
    assert_match(/no prebuilt parsers for linux-arm64/i, out)
    refute_match(/404/, out)
  end

  def test_get_all_reports_the_parsers_that_failed_to_build
    fake_platform("linux-gnu", "aarch64")
    pins = CLI::FAVEOD_PARSERS.to_h { |lang| [lang, { repo: "unused", ref: "unused" }] }
    pins.delete("haml")
    build_stub = ->(lang, pin) { !pin.nil? && lang != "cobol" }

    result, out = forbid_downloads do
      CLI.stub(:fetch_faveod_pins, pins) do
        CLI.stub(:build_faveod_parser_from_source, build_stub) do
          capture_stdout { CLI.get_all }
        end
      end
    end

    refute result
    assert_match(/Failed: cobol, haml/, out)
  end

  def test_get_all_skips_parsers_that_are_already_installed
    fake_platform("linux-gnu", "aarch64")
    FileUtils.mkdir_p(CLI.parser_dir)
    File.write(File.join(CLI.parser_dir, "libtree-sitter-ruby.so"), "installed")
    built = []
    pins = CLI::FAVEOD_PARSERS.to_h { |lang| [lang, { repo: "unused", ref: "unused" }] }
    build_stub = lambda do |lang, _pin|
      built << lang
      true
    end

    CLI.stub(:fetch_faveod_pins, pins) do
      CLI.stub(:build_faveod_parser_from_source, build_stub) do
        capture_stdout { CLI.get_all }
      end
    end

    refute_includes built, "ruby"
    assert_equal "installed", File.read(File.join(CLI.parser_dir, "libtree-sitter-ruby.so"))
  end

  # --- doctor ---

  def test_doctor_says_when_the_platform_has_no_prebuilt
    fake_platform("linux-gnu", "aarch64")

    report = CLI.doctor_report(check_upstream: false)

    assert_match(/Platform: linux-arm64/, report)
    assert_match(/no Faveod prebuilt/, report)
  end

  def test_doctor_does_not_mention_it_on_a_supported_platform
    fake_platform("linux-gnu", "x86_64")

    report = CLI.doctor_report(check_upstream: false)

    refute_match(/no Faveod prebuilt/, report)
  end

  # --- gem install (extconf.rb) ---

  def run_extconf(host_os, host_cpu)
    workdir = File.join(@temp_home, "ext")
    FileUtils.mkdir_p(workdir)
    # A proxy nothing listens on: the run fails fast if it tries the network.
    # Strip Bundler env vars because `gem install` runs extconf.rb outside Bundler.
    env = unbundled_env(
      "HOME" => @temp_home,
      "https_proxy" => "http://127.0.0.1:9",
      "no_proxy" => ""
    )
    script = <<~RUBY
      raise "Bundler must not be loaded when testing extconf.rb" if defined?(Bundler)
      require "rbconfig"
      RbConfig::CONFIG["host_os"] = #{host_os.dump}
      RbConfig::CONFIG["host_cpu"] = #{host_cpu.dump}
      load #{EXTCONF.dump}
    RUBY
    out, status = Open3.capture2e(env, RbConfig.ruby, "-e", script, chdir: workdir)
    [out, status, workdir]
  end

  def test_gem_install_explains_the_missing_prebuilt_instead_of_failing_with_404
    out, status, workdir = run_extconf("linux-gnu", "aarch64")

    assert status.success?, out
    assert_match(/no prebuilt parsers for linux-arm64/i, out)
    assert_match(/textbringer-tree-sitter get-all/, out)
    refute_match(/Downloading parsers from Faveod/, out)
    assert File.exist?(File.join(workdir, "Makefile"))
  end
end
