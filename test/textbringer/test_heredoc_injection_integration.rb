# frozen_string_literal: true

require "test_helper"
require "textbringer/tree_sitter_config"
require "textbringer/tree_sitter/node_maps"
require "textbringer/tree_sitter/injection_maps"
require "textbringer/tree_sitter_adapter"

# Ruby heredoc injection against the real tree-sitter-ruby / tree-sitter-sql
# parsers. Skipped where they are not installed (CI does not install sql).
class HeredocInjectionIntegrationTest < Minitest::Test
  def setup
    Textbringer::Face.clear_all
    Textbringer::CONFIG.clear
    Textbringer::TreeSitter::InjectionMaps.clear
    Textbringer::TreeSitter::NodeMaps.clear_custom_maps
    Textbringer::TreeSitterConfig.define_default_faces

    skip "tree_sitter gem not available" unless tree_sitter_available?
    %i[ruby sql].each do |language|
      skip "#{language} parser not installed" unless Textbringer::TreeSitterConfig.parser_available?(language)
    end

    mode_class = Class.new(Textbringer::Mode)
    mode_class.extend(Textbringer::TreeSitterAdapter::ClassMethods)
    mode_class.use_tree_sitter(:ruby)
    @mode = mode_class.new
    @buffer = Textbringer::MockBuffer.new
    @buffer.mode = @mode
  end

  def teardown
    Textbringer::CONFIG.clear
  end

  def test_squiggly_heredoc_highlights_sql_keywords_at_host_offsets
    source = "def q\n  <<~SQL\n    SELECT name FROM users\n  SQL\nend\n"

    assert_equal :keyword, faces(source)[source.index("SELECT")]
    assert_equal :keyword, faces(source)[source.index("FROM")]
  end

  def test_plain_dash_and_quoted_heredocs_highlight_sql_keywords
    ["<<SQL\nSELECT 1\nSQL\n", "<<-SQL\n  SELECT 1\n  SQL\n", "<<~'SQL'\n  SELECT 1\nSQL\n"].each do |heredoc|
      source = "q = #{heredoc}"
      assert_equal :keyword, faces(source)[source.index("SELECT")], heredoc
    end
  end

  def test_offsets_survive_multibyte_text_before_and_inside_the_heredoc
    source = "s = 'あ'\nq = <<~SQL\n  SELECT 'い' FROM t\nSQL\n"

    assert_equal :keyword, faces(source)[source.byteindex("SELECT")]
    assert_equal :keyword, faces(source)[source.byteindex("FROM")]
  end

  def test_interpolated_heredoc_highlights_keywords_after_the_interpolation
    source = "q = <<~SQL\n  SELECT * FROM \#{table} WHERE id = \#{id}\n  ORDER BY x\nSQL\n"
    result = faces(source)

    %w[SELECT FROM WHERE ORDER].each do |keyword|
      assert_equal :keyword, result[source.index(keyword)], keyword
    end
    # The interpolation keeps the host's own highlighting.
    assert_equal :variable, result[source.index("table")]
    assert_nil result[source.index("\#{table}")]
  end

  def test_unknown_tag_keeps_the_host_string_face_only
    source = "q = <<~EOS\n  SELECT 1\nEOS\n"

    assert_nil faces(source)[source.index("SELECT")]
  end

  def test_no_injected_highlights_when_disabled
    Textbringer::CONFIG[:tree_sitter_injection] = false
    source = "q = <<~SQL\n  SELECT 1\nSQL\n"

    assert_nil faces(source)[source.index("SELECT")]
  end

  private

  # byte offset => face name, for every highlight that starts there
  def faces(source)
    @buffer.content = source
    ctx = Textbringer::HighlightContext.new(
      buffer: @buffer,
      highlight_start: 0,
      highlight_end: source.bytesize,
      highlight_on: {},
      highlight_off: {}
    )
    @mode.highlight(ctx)
    ctx.highlight_on.transform_values(&:name)
  end

  def tree_sitter_available?
    require "tree_sitter"
    true
  rescue LoadError
    false
  end
end
