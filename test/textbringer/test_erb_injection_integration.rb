# frozen_string_literal: true

require "test_helper"
require "textbringer/tree_sitter_config"
require "textbringer/tree_sitter/node_maps"
require "textbringer/tree_sitter/injection_maps"
require "textbringer/tree_sitter_adapter"

# End-to-end ERB highlighting against the real tree-sitter-embedded-template,
# tree-sitter-html, and tree-sitter-ruby parsers. Skipped where those parsers
# are not installed (CI does not install parsers).
class ERBInjectionIntegrationTest < Minitest::Test
  def setup
    Textbringer::Face.clear_all
    Textbringer::CONFIG.clear
    Textbringer::TreeSitter::InjectionMaps.clear
    Textbringer::TreeSitter::NodeMaps.clear_custom_maps
    Textbringer::TreeSitterConfig.define_default_faces

    skip "tree_sitter gem not available" unless tree_sitter_available?
    %i[embedded-template html ruby].each do |language|
      skip "#{language} parser not installed" unless Textbringer::TreeSitterConfig.parser_available?(language)
    end

    # Level 4 also paints operators and punctuation; the default level is
    # checked separately below.
    Textbringer::CONFIG[:tree_sitter_highlight_level] = 4

    @mode = build_mode(:"embedded-template")
    @buffer = Textbringer::MockBuffer.new
    @buffer.mode = @mode
  end

  def teardown
    Textbringer::CONFIG.clear
  end

  def test_split_html_tags_and_attributes_highlight_intact
    source = <<~ERB
      <% if @user %>
        <a href="<%= @user.url %>" class="<%= cls %>">こんにちは<%= @user.name %></a>
      <% else %>
        <p>Guest</p>
      <% end %>
    ERB

    faces = painted_faces(source)

    assert_token_face(source, faces, "<%", :keyword)
    assert_token_face(source, faces, "if", :keyword)
    assert_token_face(source, faces, "@user", :variable)
    assert_token_face(source, faces, "a", :property, offset: source.byteindex("<a") + 1)
    assert_token_face(source, faces, "href", :property)
    assert_token_face(source, faces, "class", :property)
    assert_token_face(source, faces, "こんにちは", :string)
    assert_token_face(source, faces, "a", :property, offset: source.byteindex("</a>") + 2)
    assert_token_face(source, faces, "else", :keyword)
    assert_token_face(source, faces, "p", :property, offset: source.byteindex("<p>") + 1)
    assert_token_face(source, faces, "Guest", :string)
    assert_token_face(source, faces, "end", :keyword)
  end

  def test_ruby_control_flow_keywords_across_tags_highlight_as_keyword
    source = <<~ERB
      <% if a %>1<% elsif b %>2<% else %>3<% end %>
      <% case x %><% when :a %>A<% end %>
      <% begin %>1<% rescue => e %>2<% ensure %>3<% end %>
      <%= form_with(url: "/x") do |f| %>ok<% bar; end %>
    ERB

    faces = painted_faces(source)

    %w[if elsif else case when begin rescue ensure do].each do |kw|
      assert_token_face(source, faces, kw, :keyword)
    end
    # Every `end` (including `<% bar; end %>`) must be :keyword, never :variable or nil.
    offset = 0
    end_count = 0
    while (idx = source.byteindex("end", offset))
      assert_equal [:keyword] * 3, faces[idx, 3], "Expected 'end' at byte #{idx} to be :keyword"
      end_count += 1
      offset = idx + 3
    end
    assert_equal 4, end_count
  end

  def test_ruby_line_comment_does_not_swallow_following_erb_tag
    source = <<~ERB
      <% if x %>
      <% # ruby comment %>
      <% end %>
    ERB

    faces = painted_faces(source)

    assert_token_face(source, faces, "if", :keyword)
    assert_token_face(source, faces, "# ruby comment ", :comment)
    assert_token_face(source, faces, "end", :keyword)
  end

  def test_erb_comment_directive_preserves_comment_body_face
    source = "<%# ERB comment %>\n<%# 日本語コメント %>\n"

    faces = painted_faces(source)

    assert_token_face(source, faces, "<%#", :keyword)
    assert_token_face(source, faces, " ERB comment ", :comment)
    assert_token_face(source, faces, " 日本語コメント ", :comment)
    assert_token_face(source, faces, "%>", :keyword)
  end

  def test_html_range_clipping_preserves_highlights_around_embedded_erb
    source = <<~ERB
      <div class="a <%= extra %> b">link</div>
      <!-- hello <%= name %> -->
    ERB

    faces = painted_faces(source)

    assert_token_face(source, faces, "div", :property, offset: source.byteindex("<div") + 1)
    assert_token_face(source, faces, "class", :property)
    assert_token_face(source, faces, "a ", :string, offset: source.byteindex('"a ') + 1)
    assert_token_face(source, faces, "<%=", :keyword, offset: source.byteindex("<%= extra"))
    assert_token_face(source, faces, "extra", :variable)
    assert_token_face(source, faces, " b", :string, offset: source.byteindex(' b"'))
    assert_token_face(source, faces, "<!-- hello ", :comment)
    assert_token_face(source, faces, "name", :variable)
    assert_token_face(source, faces, " -->", :comment)
  end

  def test_additional_delimiters_and_graphql_directive
    source = <<~ERB
      <%- a = 1 -%>
      <%|= a %>
      <%% literal %%>
      <%graphql query { viewer { id } } %>
    ERB

    faces = painted_faces(source)

    %w[<%- -%> <%|= <%% <%graphql].each do |delim|
      assert_token_face(source, faces, delim, :keyword)
    end
    # graphql_directive's code is GraphQL, not Ruby, so `query` must not be painted as Ruby :variable.
    assert_equal [nil] * "query".bytesize, faces[source.byteindex("query"), "query".bytesize]
  end

  def test_mode_registered_with_erb_or_embedded_template_alias_works
    source = "<p><%= @name %></p>\n"

    [:erb, :embedded_template].each do |alias_lang|
      mode = build_mode(alias_lang)
      buffer = Textbringer::MockBuffer.new
      buffer.mode = mode
      faces = painted_faces(source, mode: mode, buffer: buffer)

      assert_token_face(source, faces, "p", :property, offset: source.byteindex("<p>") + 1)
      assert_token_face(source, faces, "<%=", :keyword)
      assert_token_face(source, faces, "@name", :variable)
    end
  end

  def test_default_level_3_highlights_erb_ruby_html_text_and_tag_names
    Textbringer::CONFIG.delete(:tree_sitter_highlight_level)
    source = "<%# note %>\n<% if @x %><p>hello</p><% end %>\n"

    faces = painted_faces(source)

    assert_token_face(source, faces, " note ", :comment)
    assert_token_face(source, faces, "if", :keyword)
    assert_token_face(source, faces, "hello", :string)
    assert_token_face(source, faces, "p", :property, offset: source.byteindex("<p>") + 1)
    assert_token_face(source, faces, "p", :property, offset: source.byteindex("</p>") + 2)
    assert_token_face(source, faces, "end", :keyword)
  end

  def test_no_injected_highlights_when_injection_disabled
    Textbringer::CONFIG[:tree_sitter_injection] = false
    source = "<% if @x %><p>hello</p><% end %>\n"

    faces = painted_faces(source)

    assert_token_face(source, faces, "<%", :keyword)
    assert_equal [nil] * 2, faces[source.byteindex("if"), 2]
    assert_equal [nil] * 5, faces[source.byteindex("hello"), 5]
  end

  def test_graceful_degradation_when_html_parser_unavailable
    source = "<% if @x %><p>hello</p><% end %>\n"
    original_get = @mode.method(:get_injected_parser)
    @mode.define_singleton_method(:get_injected_parser) do |lang|
      lang == :html ? nil : original_get.call(lang)
    end

    faces = painted_faces(source)

    assert_token_face(source, faces, "<%", :keyword)
    assert_token_face(source, faces, "if", :keyword)
    assert_token_face(source, faces, "end", :keyword)
    assert_equal [nil] * 5, faces[source.byteindex("hello"), 5]
  end

  private

  def build_mode(language)
    mode_class = Class.new(Textbringer::Mode)
    mode_class.extend(Textbringer::TreeSitterAdapter::ClassMethods)
    mode_class.use_tree_sitter(language)
    mode_class.new
  end

  # Replays highlight_on/highlight_off identically to Textbringer::Window#redisplay
  # and returns the active face name at each byte offset.
  def painted_faces(source, mode: @mode, buffer: @buffer)
    buffer.content = source
    ctx = Textbringer::HighlightContext.new(
      buffer: buffer,
      highlight_start: 0,
      highlight_end: source.bytesize,
      highlight_on: {},
      highlight_off: {}
    )
    mode.highlight(ctx)

    current = nil
    Array.new(source.bytesize) do |offset|
      current = nil if ctx.highlight_off[offset]
      face = ctx.highlight_on[offset]
      current = face.name if face
      current
    end
  end

  def assert_token_face(source, faces, token, expected_face, offset: nil)
    pos = offset || source.byteindex(token)
    refute_nil pos, "Token #{token.inspect} not found in source"
    assert_equal [expected_face] * token.bytesize, faces[pos, token.bytesize],
      "Expected #{token.inspect} at byte #{pos} to be #{expected_face.inspect}, got #{faces[pos, token.bytesize].inspect}"
  end

  def tree_sitter_available?
    require "tree_sitter"
    true
  rescue LoadError
    false
  end
end
