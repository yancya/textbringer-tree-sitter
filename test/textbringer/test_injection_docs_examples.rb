# frozen_string_literal: true

require "test_helper"
require "textbringer/tree_sitter_config"
require "textbringer/tree_sitter/node_maps"
require "textbringer/tree_sitter/injection_maps"
require "textbringer/tree_sitter_adapter"

# Pins the claims and examples of docs/language-injection.md that no other
# test covers, against the real parsers. Skipped where they are not installed.
class InjectionDocsExamplesTest < Minitest::Test
  InjectionMaps = Textbringer::TreeSitter::InjectionMaps

  def setup
    Textbringer::Face.clear_all
    Textbringer::CONFIG.clear
    InjectionMaps.clear
    Textbringer::TreeSitter::NodeMaps.clear_custom_maps
    Textbringer::TreeSitterConfig.define_default_faces

    skip "tree_sitter gem not available" unless tree_sitter_available?
  end

  def teardown
    Textbringer::CONFIG.clear
    InjectionMaps.clear
  end

  def test_heredoc_tag_resolves_through_a_language_alias
    need :ruby, :javascript
    source = "x = <<~JS\n  const a = 1;\nJS\n"

    assert_equal :keyword, painted(:ruby, source)[source.index("const")]
  end

  def test_heredoc_tag_that_only_contains_a_language_name_is_not_injected
    need :ruby, :sql
    source = "x = <<~SQL_QUERY\n  SELECT 1\nSQL_QUERY\n"

    assert_equal :string, painted(:ruby, source)[source.index("SELECT")]
  end

  def test_highlight_level_applies_to_injected_code
    need :ruby, :sql
    Textbringer::CONFIG[:tree_sitter_highlight_level] = 1
    source = "x = <<~SQL\n  SELECT 1 -- note\nSQL\n"
    faces = painted(:ruby, source)

    assert_equal :string, faces[source.index("SELECT")]
    assert_equal :comment, faces[source.index("-- note")]
  end

  def test_custom_rule_highlights_every_heredoc_as_sql
    need :ruby, :sql
    InjectionMaps.register(:ruby, [
      { node_type: :heredoc_body, content: :heredoc_content, language: :sql }
    ])
    source = "x = <<~EOS\n  SELECT 1\nEOS\n"

    assert_equal :keyword, painted(:ruby, source)[source.index("SELECT")]
  end

  def test_custom_tags_on_top_of_the_bundled_resolver
    need :ruby, :sql, :json
    maps = InjectionMaps
    my_tags = { query: :sql, payload: :json }

    maps.register(:ruby, [
      {
        node_type: :heredoc_body,
        content: :heredoc_content,
        language: lambda { |node, source|
          tag = maps::RUBY_HEREDOC_LANGUAGE_RESOLVER.call(node, source)
          my_tags.fetch(tag, tag)
        }
      }
    ])

    query = "x = <<~QUERY\n  SELECT 1\nQUERY\n"
    assert_equal :keyword, painted(:ruby, query)[query.index("SELECT")]

    json = "x = <<~JSON\n  {\"a\": 2}\nJSON\n"
    assert_equal :number, painted(:ruby, json)[json.index("2")]
  end

  def test_heredoc_inside_erb_is_not_injected_a_second_time
    need :"embedded-template", :html, :ruby, :sql
    source = "<%= q = <<~SQL\n  SELECT 1\nSQL\n%>\n"

    assert_equal :string, painted(:"embedded-template", source)[source.index("SELECT")]
  end

  def test_erb_reads_the_text_outside_the_tags_as_html_even_in_a_yaml_template
    need :"embedded-template", :html, :ruby
    source = "host: <%= ENV['H'] %>\nport: 5432\n"
    faces = painted(:"embedded-template", source)

    assert_equal :string, faces[source.index("host")]
    assert_equal :string, faces[source.index("5432")]
    assert_equal :constant, faces[source.index("ENV")]
  end

  def test_erb_keeps_delimiters_and_comments_when_injection_is_off
    need :"embedded-template", :html, :ruby
    Textbringer::CONFIG[:tree_sitter_injection] = false
    source = "<p><%= user.name %></p><%# note %>\n"
    faces = painted(:"embedded-template", source)

    assert_equal :keyword, faces[source.index("<%=")]
    assert_equal :comment, faces[source.index("note")]
    assert_nil faces[source.index("user")]
    assert_nil faces[source.index("p>")]
  end

  private

  def need(*languages)
    languages.each do |language|
      skip "#{language} parser not installed" unless Textbringer::TreeSitterConfig.parser_available?(language)
    end
  end

  # The face each byte ends up with, replaying on/off as Window#redisplay does.
  def painted(language, source)
    mode_class = Class.new(Textbringer::Mode)
    mode_class.extend(Textbringer::TreeSitterAdapter::ClassMethods)
    mode_class.use_tree_sitter(language)
    buffer = Textbringer::MockBuffer.new
    buffer.mode = mode_class.new
    buffer.content = source
    ctx = Textbringer::HighlightContext.new(
      buffer: buffer,
      highlight_start: 0,
      highlight_end: source.bytesize,
      highlight_on: {},
      highlight_off: {}
    )
    buffer.mode.highlight(ctx)

    current = nil
    Array.new(source.bytesize) do |i|
      current = nil if ctx.highlight_off[i]
      current = ctx.highlight_on[i].name if ctx.highlight_on[i]
      current
    end
  end

  def tree_sitter_available?
    require "tree_sitter"
    true
  rescue LoadError
    false
  end
end
