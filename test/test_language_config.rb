# frozen_string_literal: true

require_relative "test_helper"
require "stringio"

# Load the CLI module
load File.expand_path("../exe/textbringer-tree-sitter", __dir__)

class TestLanguageConfig < Minitest::Test
  include TextbringerTreeSitterCLI

  def setup
    @temp_home = Dir.mktmpdir
    @original_home = ENV["HOME"]
    ENV["HOME"] = @temp_home
  end

  def teardown
    ENV["HOME"] = @original_home
    FileUtils.rm_rf(@temp_home) if @temp_home && File.exist?(@temp_home)
  end

  def test_language_config_faveod
    config = TextbringerTreeSitterCLI::LanguageConfig.new("ruby", { source: :faveod })
    assert config.faveod?
    refute config.github?
    assert_nil config.repo
  end

  def test_language_config_github_minimal
    config = TextbringerTreeSitterCLI::LanguageConfig.new("elixir", {
      repo: "elixir-lang/tree-sitter-elixir"
    })
    refute config.faveod?
    assert config.github?
    assert_equal "elixir-lang/tree-sitter-elixir", config.repo
    assert_equal "main", config.branch
    assert_nil config.commit
    assert_nil config.subdir
  end

  def test_language_config_github_full
    config = TextbringerTreeSitterCLI::LanguageConfig.new("zig", {
      repo: "maxxnino/tree-sitter-zig",
      branch: "master",
      commit: "abc123",
      subdir: "zig",
      build_cmd: "cc -o {output} {src}/parser.c"
    })
    assert_equal "maxxnino/tree-sitter-zig", config.repo
    assert_equal "master", config.branch
    assert_equal "abc123", config.commit
    assert_equal "zig", config.subdir
    assert_equal "cc -o {output} {src}/parser.c", config.build_cmd
  end

  def test_language_config_missing_repo
    error = assert_raises(ArgumentError) do
      TextbringerTreeSitterCLI::LanguageConfig.new("test", {})
    end
    assert_match(/Missing 'repo'/, error.message)
  end

  def test_load_curated_languages
    curated = TextbringerTreeSitterCLI.load_curated_languages

    # Check Faveod parsers
    assert curated.key?("ruby")
    assert curated.key?("python")
    assert curated["ruby"].faveod?

    # Check build-required parsers
    assert curated.key?("hcl")
    assert curated.key?("yaml")
    assert curated["hcl"].github?
    assert_equal "mitchellh/tree-sitter-hcl", curated["hcl"].repo
  end

  def test_load_user_languages_no_file
    user_langs = TextbringerTreeSitterCLI.load_user_languages
    assert_empty user_langs
  end

  def test_load_user_languages_valid
    config_file = TextbringerTreeSitterCLI.user_config_file
    FileUtils.mkdir_p(File.dirname(config_file))

    yaml_content = <<~YAML
      elixir:
        repo: elixir-lang/tree-sitter-elixir
      zig:
        repo: maxxnino/tree-sitter-zig
        branch: master
    YAML

    File.write(config_file, yaml_content)

    user_langs = TextbringerTreeSitterCLI.load_user_languages

    assert_equal 2, user_langs.size
    assert user_langs.key?("elixir")
    assert user_langs.key?("zig")
    assert_equal "elixir-lang/tree-sitter-elixir", user_langs["elixir"].repo
    assert_equal "main", user_langs["elixir"].branch
    assert_equal "maxxnino/tree-sitter-zig", user_langs["zig"].repo
    assert_equal "master", user_langs["zig"].branch
  end

  def test_yaml_sources_and_invalid_entries_are_handled_individually
    cli = TextbringerTreeSitterCLI
    FileUtils.mkdir_p(File.dirname(cli.user_config_file))
    File.write(cli.user_config_file, <<~YAML)
      groovy:
        source: faveod
      broken:
        branch: main
      zig:
        source: github
        repo: example/tree-sitter-zig
    YAML

    languages = nil
    _, err = capture_io { languages = cli.load_user_languages }
    assert_equal %w[groovy zig], languages.keys
    assert languages["groovy"].faveod?
    assert languages["zig"].github?
    assert_includes err, "broken"
  end

  def test_get_exits_with_failure_when_map_generation_fails
    cli = TextbringerTreeSitterCLI
    cli.stub(:get_parser, true) do
      cli.stub(:generate_node_map, false) do
        capture_io do
          assert_equal 1, assert_raises(SystemExit) { cli.run(%w[get markdown]) }.status
          assert_equal 0, assert_raises(SystemExit) { cli.run(%w[get markdown --no-map]) }.status
        end
      end
    end
  end

  def test_get_all_exits_with_failure_on_download_error
    error = OpenURI::HTTPError.new("download failed", nil)
    with_download(->(*) { raise error }) do
      capture_io do
        assert_equal 1, assert_raises(SystemExit) { TextbringerTreeSitterCLI.run(["get-all"]) }.status
      end
    end
  end

  def test_get_all_reports_installation_and_checksum_and_extraction_failures
    cli = TextbringerTreeSitterCLI
    filename = "libtree-sitter-ruby#{cli.dylib_ext}"
    archive = StringIO.new
    Zlib::GzipWriter.wrap(archive) do |gz|
      Gem::Package::TarWriter.new(gz) do |tar|
        tar.add_file_simple(filename, 0o644, 4) { |io| io.write("test") }
      end
    end

    payload = archive.string
    download = ->(*, &block) { block.call(StringIO.new(payload)) }
    with_download(download) do
      capture_io do
        assert_equal 0, assert_raises(SystemExit) { cli.run(["get-all"]) }.status
        assert_equal "test", File.read(File.join(cli.parser_dir, filename))

        payload = "not a gzip archive"
        assert_equal 1, assert_raises(SystemExit) { cli.run(["get-all"]) }.status
        File.delete(cli.checksums_file)
        assert_equal 1, assert_raises(SystemExit) { cli.run(["get-all"]) }.status
      end
    end
  end

  def test_load_user_languages_malformed
    config_file = TextbringerTreeSitterCLI.user_config_file
    FileUtils.mkdir_p(File.dirname(config_file))

    # Invalid YAML
    File.write(config_file, "invalid: yaml: content: [")

    # Should not raise, just return empty hash and warn
    user_langs = nil
    _out, err = capture_io do
      user_langs = TextbringerTreeSitterCLI.load_user_languages
    end

    assert_empty user_langs
    assert_match(/Warning.*Failed to load user config/, err)
  end

  def test_all_languages_merges_correctly
    # Create user config that overrides ruby
    config_file = TextbringerTreeSitterCLI.user_config_file
    FileUtils.mkdir_p(File.dirname(config_file))

    yaml_content = <<~YAML
      ruby:
        repo: my-fork/tree-sitter-ruby
        branch: experimental
      elixir:
        repo: elixir-lang/tree-sitter-elixir
    YAML

    File.write(config_file, yaml_content)

    all_langs = TextbringerTreeSitterCLI.all_languages

    # User-defined ruby should override curated
    assert all_langs["ruby"].github?
    assert_equal "my-fork/tree-sitter-ruby", all_langs["ruby"].repo
    assert_equal "experimental", all_langs["ruby"].branch

    # User-defined elixir should be present
    assert all_langs.key?("elixir")
    assert_equal "elixir-lang/tree-sitter-elixir", all_langs["elixir"].repo

    # Other curated languages should still be present
    assert all_langs.key?("python")
    assert all_langs.key?("hcl")
  end

  def test_init_config_creates_file
    config_file = TextbringerTreeSitterCLI.user_config_file
    refute File.exist?(config_file)

    out, _err = capture_io do
      TextbringerTreeSitterCLI.init_config
    end

    assert File.exist?(config_file)
    assert_match(/Created:.*languages\.yml/, out)

    content = File.read(config_file)
    assert_match(/Custom Tree-sitter Languages Configuration/, content)
    assert_match(/elixir:/, content)
  end

  def test_kotlin_and_swift_build_cmd_include_scanner
    [:kotlin, :swift].each do |lang|
      info = TextbringerTreeSitterCLI::BUILD_PARSERS[lang]
      result = info[:build_cmd].call("/dummy/src", "/dummy/out.dylib")
      assert result.any? { |arg| arg.include?("scanner.c") },
        "#{lang}'s build_cmd should include scanner.c"
    end
  end

  def test_swift_branch_has_generated_files
    info = TextbringerTreeSitterCLI::BUILD_PARSERS[:swift]
    refute_equal "main", info[:branch],
      "swift's main branch lacks parser.c; should use a tag with generated files"
  end

  def test_build_cmd_lambdas_return_array
    TextbringerTreeSitterCLI::BUILD_PARSERS.each do |lang, info|
      result = info[:build_cmd].call("/dummy/src", "/dummy/out.dylib")
      assert_kind_of Array, result,
        "#{lang}'s build_cmd should return an Array (String causes Open3.capture2e to run via shell)"
      result.each_with_index do |elem, i|
        assert_kind_of String, elem,
          "#{lang}'s build_cmd[#{i}] should be a String"
      end
    end
  end

  def test_guess_build_cmd_returns_array
    Dir.mktmpdir do |tmpdir|
      src_dir = File.join(tmpdir, "src")
      FileUtils.mkdir_p(src_dir)

      # Case without scanner
      File.write(File.join(src_dir, "parser.c"), "")
      result = TextbringerTreeSitterCLI.guess_build_cmd(tmpdir, "/dummy/out.dylib")
      assert_kind_of Array, result, "guess_build_cmd (no scanner) should return an Array"

      # Case with .c scanner
      File.write(File.join(src_dir, "scanner.c"), "")
      result = TextbringerTreeSitterCLI.guess_build_cmd(tmpdir, "/dummy/out.dylib")
      assert_kind_of Array, result, "guess_build_cmd (.c scanner) should return an Array"
      assert_includes result, "cc"

      # Case with .cc scanner
      FileUtils.rm(File.join(src_dir, "scanner.c"))
      File.write(File.join(src_dir, "scanner.cc"), "")
      result = TextbringerTreeSitterCLI.guess_build_cmd(tmpdir, "/dummy/out.dylib")
      assert_kind_of Array, result, "guess_build_cmd (.cc scanner) should return an Array"
      assert_includes result, "c++"
      assert_includes result, "-std=c++14"
    end
  end

  def test_get_preserves_edited_node_map_until_explicit_regeneration
    require "tree_sitter"
    cli = TextbringerTreeSitterCLI
    FileUtils.mkdir_p(cli.parser_dir)
    FileUtils.touch(File.join(cli.parser_dir, "libtree-sitter-markdown#{cli.dylib_ext}"))
    path = File.join(cli.node_map_dir, "markdown.rb")
    language = Struct.new(:symbol_count).new(0)

    cli.stub(:get_parser, true) do
      TreeSitter::Language.stub(:load, language) do
        capture_io do
          assert_predicate assert_raises(SystemExit) { cli.run(%w[get markdown]) }, :success?
          generated = File.read(path)
          File.write(path, "# custom mapping\n")
          assert_predicate assert_raises(SystemExit) { cli.run(%w[get markdown]) }, :success?
          assert_equal "# custom mapping\n", File.read(path)
          assert_predicate assert_raises(SystemExit) { cli.run(%w[generate-map markdown]) }, :success?
          assert_equal generated, File.read(path)
        end
      end
    end
  end

  def test_init_config_file_exists
    config_file = TextbringerTreeSitterCLI.user_config_file
    FileUtils.mkdir_p(File.dirname(config_file))
    File.write(config_file, "existing: content")

    out, _err = capture_io do
      TextbringerTreeSitterCLI.init_config
    end

    assert_match(/already exists/, out)
    assert_equal "existing: content", File.read(config_file)
  end

  def test_cxx_scanner_grammars_compile_parser_c_as_c_on_linux
    %i[hcl sql].each do |lang|
      cmd = TextbringerTreeSitterCLI::BUILD_PARSERS[lang][:build_cmd].call("/src", "/out.so")
      linux = RbConfig::CONFIG["host_os"].include?("linux")
      assert_equal linux ? "cc" : "c++", cmd.first
      assert_equal linux, cmd.include?("-lstdc++")
      assert_includes cmd, "/src/src/scanner.cc"
    end
  end

  # A generated map would be merged over the bundled one and change its colors
  def test_get_does_not_generate_a_node_map_for_bundled_languages
    cli = TextbringerTreeSitterCLI
    %w[embedded-template erb ruby].each do |lang|
      cli.stub(:get_parser, true) do
        cli.stub(:generate_node_map, ->(*) { flunk "generated a node map for #{lang}" }) do
          out, = capture_io { assert_raises(SystemExit) { cli.run(["get", lang]) } }
          assert_match(/Using default node_map/, out)
        end
      end
    end
  end

  private

  # These tests cover the prebuilt tarball path. Pin it, because on a platform
  # Faveod has no prebuilt for (linux-arm64, macos-x64) get-all builds from
  # source instead and never reaches the stubbed tarball download.
  def with_download(download)
    Textbringer::TreeSitter::Platform.stub(:faveod_prebuilt?, true) do
      URI.stub(:open, download) do
        previous = ENV.delete("TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD")
        yield
      ensure
        ENV["TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD"] = previous
      end
    end
  end
end
