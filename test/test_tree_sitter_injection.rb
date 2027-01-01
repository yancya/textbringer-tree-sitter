# frozen_string_literal: true

require_relative "test_helper"
require "stringio"
require "textbringer/tree_sitter_adapter"
require "textbringer/tree_sitter/injection_maps"

# Minimal duck-typed Tree-sitter node double: no real parser needed to
# exercise the injection engine's tree-walking and offset math.
class FakeNode
  attr_reader :type, :start_byte, :end_byte, :children

  def initialize(type, start_byte, end_byte, children = [])
    @type = type
    @start_byte = start_byte
    @end_byte = end_byte
    @children = children
  end

  def child_count
    children.size
  end

  def child(i)
    children[i]
  end
end

FakeTree = Struct.new(:root_node)

class FakeParser
  def initialize(tree)
    @tree = tree
  end

  def parse_string(_old_tree, _text)
    @tree
  end
end

# Like FakeParser, but keeps the text it was asked to parse.
class RecordingParser
  attr_reader :texts

  def initialize(tree)
    @tree = tree
    @texts = []
  end

  def parse_string(_old_tree, text)
    @texts << text
    @tree
  end
end

class TestTreeSitterInjection < Minitest::Test
  def setup
    Textbringer::Face.clear_all
    Textbringer::CONFIG.clear
    Textbringer::TreeSitter::InjectionMaps.clear
    Textbringer::TreeSitterAdapter::InjectedTreeCache.clear
    Textbringer::TreeSitter::NodeMaps.clear_custom_maps

    Textbringer::TreeSitterConfig.define_default_faces

    @test_mode_class = Class.new(Textbringer::Mode)
    @test_mode_class.extend(Textbringer::TreeSitterAdapter::ClassMethods)
    @test_mode_class.use_tree_sitter(:ruby)

    @mode = @test_mode_class.new
    @buffer = Textbringer::MockBuffer.new
    @buffer.mode = @mode
  end

  def content_node(source_offset, text)
    FakeNode.new(:heredoc_content, source_offset, source_offset + text.bytesize)
  end

  def host_root(content)
    FakeNode.new(:program, 0, 100, [
      FakeNode.new(:heredoc_body, content.start_byte, content.end_byte, [content])
    ])
  end

  def ctx_for(source)
    Textbringer::HighlightContext.new(
      buffer: @buffer,
      highlight_start: 0,
      highlight_end: source.bytesize,
      highlight_on: {},
      highlight_off: {}
    )
  end

  def sql_injection_map(language: :sql)
    [{ node_type: :heredoc_body, content: :heredoc_content, language: language }]
  end

  def test_injects_and_highlights_content_with_offset
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    Textbringer::TreeSitter::NodeMaps.register(:sql, { select_kw: :keyword })

    inner_text = "select_kw"
    offset = 10
    content = content_node(offset, inner_text)
    root = host_root(content)

    inner_root = FakeNode.new(:select_kw, 0, inner_text.bytesize)
    fake_tree = FakeTree.new(inner_root)
    @mode.define_singleton_method(:get_injected_parser) { |_lang| FakeParser.new(fake_tree) }

    source = " " * 100
    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, root, source, 0)

    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[offset]
    assert_equal true, ctx.highlight_off[offset + inner_text.bytesize]
  end

  def test_offset_accounts_for_base_pos
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    Textbringer::TreeSitter::NodeMaps.register(:sql, { select_kw: :keyword })

    inner_text = "select_kw"
    content = content_node(10, inner_text)
    root = host_root(content)
    inner_root = FakeNode.new(:select_kw, 0, inner_text.bytesize)
    fake_tree = FakeTree.new(inner_root)
    @mode.define_singleton_method(:get_injected_parser) { |_lang| FakeParser.new(fake_tree) }

    source = " " * 100
    ctx = ctx_for(source)
    base_pos = 1000
    @mode.send(:highlight_injections, ctx, root, source, base_pos)

    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[base_pos + 10]
  end

  def test_resolves_language_via_proc
    resolver = ->(_node, _source) { :sql }
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map(language: resolver))
    Textbringer::TreeSitter::NodeMaps.register(:sql, { select_kw: :keyword })

    inner_text = "select_kw"
    content = content_node(5, inner_text)
    root = host_root(content)
    inner_root = FakeNode.new(:select_kw, 0, inner_text.bytesize)
    fake_tree = FakeTree.new(inner_root)
    @mode.define_singleton_method(:get_injected_parser) { |lang| lang == :sql ? FakeParser.new(fake_tree) : nil }

    source = " " * 100
    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, root, source, 0)

    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[5]
  end

  def test_skips_silently_when_no_injection_map_registered
    content = content_node(5, "select_kw")
    root = host_root(content)

    source = " " * 100
    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, root, source, 0)

    assert_empty ctx.highlight_on
  end

  def test_skips_silently_when_injected_parser_unavailable
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    content = content_node(5, "select_kw")
    root = host_root(content)
    @mode.define_singleton_method(:get_injected_parser) { |_lang| nil }

    source = " " * 100
    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, root, source, 0)

    assert_empty ctx.highlight_on
  end

  def test_missing_parser_logs_once_per_mode_only_in_debug_mode
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    root = host_root(content_node(0, "select"))
    log = StringIO.new
    capture = lambda do |path, mode, &block|
      assert_equal "/tmp/tree_sitter_debug.log", path
      assert_equal "a", mode
      block.call(log)
    end

    Textbringer::TreeSitterConfig.stub(:parser_available?, false) do
      File.stub(:open, capture) do
        [false, true].each do |debug|
          mode = @test_mode_class.new
          ctx = ctx_for("select")
          Textbringer::TreeSitterAdapter.stub(:debug?, debug) do
            2.times { mode.send(:highlight_injections, ctx, root, "select", 0) }
          end
          assert_empty ctx.highlight_on
          assert_equal debug ? 1 : 0, log.string.lines.size
        end
      end
    end
    assert_includes log.string, 'injected parser unavailable: "sql"'
  end

  def test_skips_silently_when_content_node_missing
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    # heredoc_body with no matching :heredoc_content child
    root = FakeNode.new(:program, 0, 100, [
      FakeNode.new(:heredoc_body, 10, 20, [FakeNode.new(:heredoc_end, 18, 20)])
    ])
    @mode.define_singleton_method(:get_injected_parser) { |_lang| raise "should not be called" }

    source = " " * 100
    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, root, source, 0)

    assert_empty ctx.highlight_on
  end

  def test_disabled_via_config_flag
    Textbringer::CONFIG[:tree_sitter_injection] = false
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    Textbringer::TreeSitter::NodeMaps.register(:sql, { select_kw: :keyword })

    inner_text = "select_kw"
    content = content_node(5, inner_text)
    root = host_root(content)
    inner_root = FakeNode.new(:select_kw, 0, inner_text.bytesize)
    fake_tree = FakeTree.new(inner_root)
    @mode.define_singleton_method(:get_injected_parser) { |_lang| FakeParser.new(fake_tree) }

    source = " " * 100
    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, root, source, 0)

    assert_empty ctx.highlight_on
  end

  def test_depth_limit_does_not_recurse_into_injected_tree
    # Register an injection map for :sql too (as if SQL could embed something else).
    # The engine must not attempt to apply it to the already-injected tree (depth 1).
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    Textbringer::TreeSitter::InjectionMaps.register(:sql, [{ node_type: :select_kw, content: :inner, language: :json }])
    Textbringer::TreeSitter::NodeMaps.register(:sql, { select_kw: :keyword })

    inner_text = "select_kw"
    content = content_node(5, inner_text)
    root = host_root(content)
    inner_root = FakeNode.new(:select_kw, 0, inner_text.bytesize, [FakeNode.new(:inner, 0, 1)])
    fake_tree = FakeTree.new(inner_root)

    calls = []
    @mode.define_singleton_method(:get_injected_parser) { |lang|
      calls << lang
      lang == :sql ? FakeParser.new(fake_tree) : (raise "should not recurse into #{lang}")
    }

    source = " " * 100
    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, root, source, 0)

    assert_equal [:sql], calls
  end

  def test_highlight_preserves_host_and_uses_byte_offsets_before_and_inside_content
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    Textbringer::TreeSitter::NodeMaps.register(:sql, { select_kw: :keyword })
    prefix = "あ = <<~SQL\n"
    inner = "/* 表 */ SELECT 1"
    source = prefix + inner + "\nSQL\n"
    @buffer.content = source
    @buffer.define_singleton_method(:point_min) { 100 }
    root = host_root(content_node(prefix.bytesize, inner))
    @mode.define_singleton_method(:get_parser) { FakeParser.new(FakeTree.new(root)) }

    parsed = []
    parser = Object.new
    parser.define_singleton_method(:parse_string) do |_old_tree, text|
      parsed << text
      FakeTree.new(FakeNode.new(:select_kw, "/* 表 */ ".bytesize, "/* 表 */ SELECT".bytesize))
    end
    @mode.define_singleton_method(:get_injected_parser) { |_language| parser }

    start = @buffer.point_min + prefix.bytesize
    keyword = start + "/* 表 */ ".bytesize
    ctx = ctx_for(source)
    @mode.highlight(ctx)
    assert_equal [inner], parsed
    assert_equal Textbringer::Face[:string], ctx.highlight_on[start]
    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[keyword]
    assert ctx.highlight_off[keyword + "SELECT".bytesize]

    Textbringer::CONFIG[:tree_sitter_injection] = false
    ctx = ctx_for(source)
    @mode.highlight(ctx)
    assert_equal [inner], parsed
    assert_equal({ start => Textbringer::Face[:string] }, ctx.highlight_on)
  end

  def test_nested_same_type_host_nodes_both_inject_last_write_wins
    # walk_for_injections is a plain top-down walk with no skip-content
    # behavior: nesting two hosts of the same node_type (unusual, but not
    # prevented) makes both fire. The outer is highlighted first, then the
    # walk descends and the inner (narrower) overwrites it on the shared
    # range, since ctx.highlight is last-write-wins. This documents that
    # behavior rather than crashing or silently dropping one.
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    Textbringer::TreeSitter::NodeMaps.register(:sql, { select_kw: :keyword, from_kw: :type })

    outer_content = content_node(0, "outer_select_kw")
    inner_content = content_node(6, "select_kw")
    inner_host = FakeNode.new(:heredoc_body, inner_content.start_byte, inner_content.end_byte, [inner_content])
    outer_host = FakeNode.new(:heredoc_body, outer_content.start_byte, outer_content.end_byte,
                               [outer_content, inner_host])
    root = FakeNode.new(:program, 0, 100, [outer_host])

    outer_tree = FakeTree.new(FakeNode.new(:from_kw, 0, "outer_select_kw".bytesize))
    inner_tree = FakeTree.new(FakeNode.new(:select_kw, 0, "select_kw".bytesize))
    trees = [outer_tree, inner_tree]
    @mode.define_singleton_method(:get_injected_parser) { |_lang| FakeParser.new(trees.shift) }

    source = " " * 100
    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, root, source, 0)

    # Both hosts fired (outer's :from_kw face, then inner's :select_kw face
    # overwrote the overlapping start offset since it's processed second).
    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[inner_content.start_byte]
  end

  # A heredoc with interpolation: tree-sitter-ruby splits the body into
  # several heredoc_content siblings separated by interpolation nodes.
  #   source bytes: [10,20) content, [20,28) interpolation, [28,39) content
  def interpolated_host_root
    FakeNode.new(:program, 0, 100, [
      FakeNode.new(:heredoc_body, 10, 42, [
        FakeNode.new(:heredoc_content, 10, 20),
        FakeNode.new(:interpolation, 20, 28),
        FakeNode.new(:heredoc_content, 28, 39),
        FakeNode.new(:heredoc_end, 39, 42)
      ])
    ])
  end

  def interpolated_source
    source = +""
    source << (" " * 10) << "SELECT a, " << "\#{table}" << " FROM dual\n" << "SQL"
    source << (" " * (100 - source.bytesize))
  end

  def test_all_content_segments_are_parsed_as_one_text_with_gaps_masked
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    Textbringer::TreeSitter::NodeMaps.register(:sql, { from_kw: :keyword })

    # FROM sits in the second segment, at relative offset 19 of the combined text.
    parser = RecordingParser.new(FakeTree.new(FakeNode.new(:from_kw, 19, 23)))
    @mode.define_singleton_method(:get_injected_parser) { |_lang| parser }

    source = interpolated_source
    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, interpolated_host_root, source, 0)

    # Same byte length as the host span, so offsets map back 1:1.
    assert_equal ["SELECT a, xxxxxxxx FROM dual\n"], parser.texts
    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[29]
    assert_equal true, ctx.highlight_off[33]
  end

  def test_injected_highlights_touching_a_masked_gap_are_dropped
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    Textbringer::TreeSitter::NodeMaps.register(:sql, { identifier: :variable, from_kw: :keyword })

    # The placeholder parses as an identifier at relative [10,18): it must
    # not paint over the host's own highlighting of the interpolation.
    inner_root = FakeNode.new(:statement, 0, 28, [
      FakeNode.new(:identifier, 10, 18),
      FakeNode.new(:from_kw, 19, 23)
    ])
    @mode.define_singleton_method(:get_injected_parser) { |_lang| FakeParser.new(FakeTree.new(inner_root)) }

    source = interpolated_source
    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, interpolated_host_root, source, 0)

    assert_nil ctx.highlight_on[20]
    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[29]
  end

  def test_gap_mask_preserves_byte_length_for_multibyte_gaps
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map)
    Textbringer::TreeSitter::NodeMaps.register(:sql, { from_kw: :keyword })

    # "#{'あ'}" is 8 bytes but 6 characters.
    source = +""
    source << (" " * 10) << "SELECT a, " << "\#{'あ'}" << " FROM dual\n" << "SQL"
    source << (" " * (100 - source.bytesize))

    parser = RecordingParser.new(FakeTree.new(FakeNode.new(:from_kw, 19, 23)))
    @mode.define_singleton_method(:get_injected_parser) { |_lang| parser }

    ctx = ctx_for(source)
    @mode.send(:highlight_injections, ctx, interpolated_host_root, source, 0)

    assert_equal ["SELECT a, xxxxxxxx FROM dual\n"], parser.texts
    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[29]
  end

  def test_self_injection_when_content_type_equals_node_type
    # ERB's :content nodes are self-injected rather than wrapping a separate child.
    Textbringer::TreeSitter::InjectionMaps.register(
      :"embedded-template",
      [{ node_type: :content, content: :content, language: :html }]
    )
    Textbringer::TreeSitter::NodeMaps.register(:html, { tag_name: :keyword })

    erb_mode_class = Class.new(Textbringer::Mode)
    erb_mode_class.extend(Textbringer::TreeSitterAdapter::ClassMethods)
    erb_mode_class.use_tree_sitter(:erb)
    erb_mode = erb_mode_class.new
    erb_buffer = Textbringer::MockBuffer.new
    erb_buffer.mode = erb_mode

    host = FakeNode.new(:content, 5, 15)
    root = FakeNode.new(:template, 0, 100, [host])

    inner_root = FakeNode.new(:tag_name, 0, 10)
    fake_tree = FakeTree.new(inner_root)
    erb_mode.define_singleton_method(:get_injected_parser) { |_lang| FakeParser.new(fake_tree) }

    source = " " * 100
    ctx = Textbringer::HighlightContext.new(
      buffer: erb_buffer,
      highlight_start: 0,
      highlight_end: source.bytesize,
      highlight_on: {},
      highlight_off: {}
    )
    erb_mode.send(:highlight_injections, ctx, root, source, 0)

    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[5]
    assert_equal true, ctx.highlight_off[15]
  end

  FakeNodeWithPoints = Struct.new(:type, :start_byte, :end_byte, :start_point, :end_point, :children) do
    def child_count
      (children || []).size
    end

    def child(i)
      children[i]
    end
  end

  class RecordingRangeParser
    attr_reader :included_ranges_history, :texts

    def initialize(tree, raise_on_parse: false)
      @tree = tree
      @raise_on_parse = raise_on_parse
      @included_ranges_history = []
      @texts = []
    end

    def included_ranges=(ranges)
      @included_ranges_history << ranges
    end

    def parse_string(_old_tree, text)
      @texts << text
      raise "parse boom" if @raise_on_parse

      @tree
    end
  end

  def test_combine_ranges_uses_included_ranges_and_clips_nodes_across_gaps
    require "tree_sitter"

    Textbringer::TreeSitter::InjectionMaps.register(
      :"embedded-template",
      [{ node_type: :content, content: :content, language: :html, combine: :ranges }]
    )
    Textbringer::TreeSitter::NodeMaps.register(:html, {
      document: :keyword, # container: must NOT paint punctuation/gaps
      comment: :comment
    })

    erb_mode_class = Class.new(Textbringer::Mode)
    erb_mode_class.extend(Textbringer::TreeSitterAdapter::ClassMethods)
    erb_mode_class.use_tree_sitter(:"embedded-template")
    erb_mode = erb_mode_class.new
    erb_buffer = Textbringer::MockBuffer.new
    erb_buffer.mode = erb_mode

    # Source: "<!-- hi <%= name %> -->"
    # content 1: [0, 8)  "<!-- hi "
    # ERB tag:   [8, 19) "<%= name %>"
    # content 2: [19, 23) " -->"
    source = "<!-- hi <%= name %> -->"
    pt = ->(col) { p = TreeSitter::Point.new; p.row = 0; p.column = col; p }
    c1 = FakeNodeWithPoints.new(:content, 0, 8, pt.call(0), pt.call(8), [])
    c2 = FakeNodeWithPoints.new(:content, 19, 23, pt.call(19), pt.call(23), [])
    root = FakeNode.new(:template, 0, source.bytesize, [c1, c2])

    # HTML parser sees one comment leaf spanning [0, 23) across the excluded ERB gap.
    html_tree = FakeTree.new(
      FakeNode.new(:document, 0, 23, [
        FakeNode.new(:comment, 0, 23)
      ])
    )
    parser = RecordingRangeParser.new(html_tree)
    erb_mode.define_singleton_method(:get_injected_parser) { |_lang| parser }

    ctx = Textbringer::HighlightContext.new(
      buffer: erb_buffer,
      highlight_start: 0,
      highlight_end: source.bytesize,
      highlight_on: {},
      highlight_off: {}
    )
    erb_mode.send(:highlight_injections, ctx, root, source, 100)

    # Set ranges once, parsed full source once, then reset to [].
    assert_equal 2, parser.included_ranges_history.size
    assert_equal [[0, 8], [19, 23]],
      parser.included_ranges_history.first.map { |r| [r.start_byte, r.end_byte] }
    assert_equal [], parser.included_ranges_history.last
    assert_equal [source], parser.texts

    # Highlight is clipped to [0, 8) and [19, 23) (shifted by base_pos=100),
    # leaving the excluded ERB range [8, 19) untouched.
    assert_equal Textbringer::Face[:comment], ctx.highlight_on[100]
    assert_equal true, ctx.highlight_off[108]
    assert_equal Textbringer::Face[:comment], ctx.highlight_on[119]
    assert_equal true, ctx.highlight_off[123]
    (108...119).each { |pos| assert_nil ctx.highlight_on[pos] }
  end

  def test_combine_ranges_resets_included_ranges_even_when_parse_raises
    require "tree_sitter"

    Textbringer::TreeSitter::InjectionMaps.register(
      :"embedded-template",
      [{ node_type: :content, content: :content, language: :html, combine: :ranges }]
    )

    erb_mode_class = Class.new(Textbringer::Mode)
    erb_mode_class.extend(Textbringer::TreeSitterAdapter::ClassMethods)
    erb_mode_class.use_tree_sitter(:"embedded-template")
    erb_mode = erb_mode_class.new
    erb_buffer = Textbringer::MockBuffer.new
    erb_buffer.mode = erb_mode

    source = "<p>hi</p>"
    pt = ->(col) { p = TreeSitter::Point.new; p.row = 0; p.column = col; p }
    c1 = FakeNodeWithPoints.new(:content, 0, source.bytesize, pt.call(0), pt.call(source.bytesize), [])
    root = FakeNode.new(:template, 0, source.bytesize, [c1])

    parser = RecordingRangeParser.new(nil, raise_on_parse: true)
    erb_mode.define_singleton_method(:get_injected_parser) { |_lang| parser }

    ctx = Textbringer::HighlightContext.new(
      buffer: erb_buffer,
      highlight_start: 0,
      highlight_end: source.bytesize,
      highlight_on: {},
      highlight_off: {}
    )
    assert_raises(RuntimeError) do
      erb_mode.send(:highlight_injections, ctx, root, source, 0)
    end
    assert_equal [], parser.included_ranges_history.last
  end

  def test_combine_ranges_falls_back_when_parser_has_no_included_ranges
    Textbringer::TreeSitter::InjectionMaps.register(
      :"embedded-template",
      [{ node_type: :content, content: :content, language: :html, combine: :ranges }]
    )
    Textbringer::TreeSitter::NodeMaps.register(:html, { tag_name: :keyword })

    erb_mode_class = Class.new(Textbringer::Mode)
    erb_mode_class.extend(Textbringer::TreeSitterAdapter::ClassMethods)
    erb_mode_class.use_tree_sitter(:"embedded-template")
    erb_mode = erb_mode_class.new
    erb_buffer = Textbringer::MockBuffer.new
    erb_buffer.mode = erb_mode

    source = "<p><%= x %></p>"
    c1 = FakeNode.new(:content, 0, 3)   # "<p>"
    c2 = FakeNode.new(:content, 11, 15) # "</p>"
    root = FakeNode.new(:template, 0, source.bytesize, [c1, c2])

    trees = [
      FakeTree.new(FakeNode.new(:tag_name, 1, 2)),
      FakeTree.new(FakeNode.new(:tag_name, 2, 3))
    ]
    parser = FakeParser.new(nil)
    parser.define_singleton_method(:parse_string) { |_old, _text| trees.shift }
    erb_mode.define_singleton_method(:get_injected_parser) { |_lang| parser }

    ctx = Textbringer::HighlightContext.new(
      buffer: erb_buffer,
      highlight_start: 0,
      highlight_end: source.bytesize,
      highlight_on: {},
      highlight_off: {}
    )
    erb_mode.send(:highlight_injections, ctx, root, source, 0)

    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[1]
    assert_equal true, ctx.highlight_off[2]
    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[13]
    assert_equal true, ctx.highlight_off[14]
  end

  def test_combine_join_newline_groups_entries_and_maps_offsets
    Textbringer::TreeSitter::InjectionMaps.register(
      :"embedded-template",
      [
        { node_type: :directive,        content: :code, language: :ruby, combine: :join_newline },
        { node_type: :output_directive, content: :code, language: :ruby, combine: :join_newline }
      ]
    )
    Textbringer::TreeSitter::NodeMaps.register(:ruby, {
      if: :keyword,
      identifier: :variable,
      end: :keyword
    })

    erb_mode_class = Class.new(Textbringer::Mode)
    erb_mode_class.extend(Textbringer::TreeSitterAdapter::ClassMethods)
    erb_mode_class.use_tree_sitter(:"embedded-template")
    erb_mode = erb_mode_class.new
    erb_buffer = Textbringer::MockBuffer.new
    erb_buffer.mode = erb_mode

    # "<% if a %><p><%= b %></p><% end %>"
    # code 1: [2, 8)   " if a "
    # code 2: [16, 19) " b "
    # code 3: [27, 32) " end "
    source = "<% if a %><p><%= b %></p><% end %>"
    root = FakeNode.new(:template, 0, source.bytesize, [
      FakeNode.new(:directive, 0, 10, [FakeNode.new(:code, 2, 8)]),
      FakeNode.new(:output_directive, 13, 21, [FakeNode.new(:code, 16, 19)]),
      FakeNode.new(:directive, 25, 34, [FakeNode.new(:code, 27, 32)])
    ])

    # Joined string: " if a \n b \n end "
    #   seg 0: [0, 6)   -> orig 2   (" if a ")  "if" at [1, 3) -> orig [3, 5)
    #   sep:   6        "\n"
    #   seg 1: [7, 10)  -> orig 16  (" b ")     "b"  at [8, 9) -> orig [17, 18)
    #   sep:   10       "\n"
    #   seg 2: [11, 16) -> orig 27  (" end ")   "end" at [12, 15) -> orig [28, 31)
    # Outer container :if spans [1, 15) -- must NOT bleed across segments.
    ruby_tree = FakeTree.new(
      FakeNode.new(:if, 1, 15, [
        FakeNode.new(:if, 1, 3),
        FakeNode.new(:identifier, 8, 9),
        FakeNode.new(:end, 12, 15)
      ])
    )
    parser = RecordingParser.new(ruby_tree)
    erb_mode.define_singleton_method(:get_injected_parser) { |_lang| parser }

    ctx = Textbringer::HighlightContext.new(
      buffer: erb_buffer,
      highlight_start: 0,
      highlight_end: source.bytesize,
      highlight_on: {},
      highlight_off: {}
    )
    erb_mode.send(:highlight_injections, ctx, root, source, 50)

    assert_equal [" if a \n b \n end "], parser.texts
    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[53]
    assert_equal true, ctx.highlight_off[55]
    assert_equal Textbringer::Face[:variable], ctx.highlight_on[67]
    assert_equal true, ctx.highlight_off[68]
    assert_equal Textbringer::Face[:keyword], ctx.highlight_on[78]
    assert_equal true, ctx.highlight_off[81]
    # Nothing leaked onto the HTML bytes between tags (orig 10..13 -> 60..63).
    (60...63).each { |pos| assert_nil ctx.highlight_on[pos] }
  end

  def test_combine_join_newline_clips_leaf_spanning_synthetic_newline
    Textbringer::TreeSitter::InjectionMaps.register(
      :"embedded-template",
      [{ node_type: :directive, content: :code, language: :ruby, combine: :join_newline }]
    )
    Textbringer::TreeSitter::NodeMaps.register(:ruby, { string_content: :string })

    erb_mode_class = Class.new(Textbringer::Mode)
    erb_mode_class.extend(Textbringer::TreeSitterAdapter::ClassMethods)
    erb_mode_class.use_tree_sitter(:"embedded-template")
    erb_mode = erb_mode_class.new
    erb_buffer = Textbringer::MockBuffer.new
    erb_buffer.mode = erb_mode

    source = "<% aa %>HTML<% bb %>"
    # seg 0: [0, 4) -> orig [2, 6)  " aa "
    # sep:   4      "\n"
    # seg 1: [5, 9) -> orig [14, 18) " bb "
    root = FakeNode.new(:template, 0, source.bytesize, [
      FakeNode.new(:directive, 0, 8, [FakeNode.new(:code, 2, 6)]),
      FakeNode.new(:directive, 12, 20, [FakeNode.new(:code, 14, 18)])
    ])

    # Leaf spans [1, 8) across the synthetic newline at index 4.
    ruby_tree = FakeTree.new(FakeNode.new(:string_content, 1, 8))
    erb_mode.define_singleton_method(:get_injected_parser) { |_lang| FakeParser.new(ruby_tree) }

    ctx = Textbringer::HighlightContext.new(
      buffer: erb_buffer,
      highlight_start: 0,
      highlight_end: source.bytesize,
      highlight_on: {},
      highlight_off: {}
    )
    erb_mode.send(:highlight_injections, ctx, root, source, 0)

    assert_equal Textbringer::Face[:string], ctx.highlight_on[3]
    assert_equal true, ctx.highlight_off[6]
    assert_equal Textbringer::Face[:string], ctx.highlight_on[14]
    assert_equal true, ctx.highlight_off[17]
    (6...14).each { |pos| assert_nil ctx.highlight_on[pos] }
  end

  # Highlights each text as its own SQL heredoc and returns the number of
  # parses. Every text is parsed into one :select_kw spanning all of it.
  def parses_while_highlighting(texts, mode: @mode, language: :sql, prefix: "")
    parses = 0
    parser = Object.new
    parser.define_singleton_method(:parse_string) do |_old_tree, text|
      parses += 1
      FakeTree.new(FakeNode.new(:select_kw, 0, text.bytesize))
    end
    mode.define_singleton_method(:get_injected_parser) { |_language| parser }
    Textbringer::TreeSitter::InjectionMaps.register(:ruby, sql_injection_map(language: language))
    Textbringer::TreeSitter::NodeMaps.register(language, { select_kw: :keyword })

    source = prefix.dup
    hosts = texts.map do |text|
      content = content_node(source.bytesize, text)
      source << text << "\n"
      FakeNode.new(:heredoc_body, content.start_byte, content.end_byte, [content])
    end
    ctx = ctx_for(source)
    mode.send(:highlight_injections, ctx, FakeNode.new(:program, 0, source.bytesize, hosts), source, 0)
    hosts.each { |host| assert_equal Textbringer::Face[:keyword], ctx.highlight_on[host.start_byte] }
    parses
  end

  def test_unchanged_injections_are_not_reparsed
    texts = Array.new(50) { |i| "SELECT #{i}" }

    assert_equal 50, parses_while_highlighting(texts)
    assert_equal 0, parses_while_highlighting(texts)
    texts[10] = "SELECT 'edited'"
    assert_equal 1, parses_while_highlighting(texts)
  end

  def test_cached_tree_follows_moved_content_and_is_shared_between_modes
    assert_equal 1, parses_while_highlighting(["SELECT 1", "SELECT 1"])
    assert_equal 0, parses_while_highlighting(["SELECT 1"], mode: @test_mode_class.new, prefix: "# あ\n")
  end

  def test_cache_is_separated_by_language
    assert_equal 1, parses_while_highlighting(["1"], language: :sql)
    assert_equal 1, parses_while_highlighting(["1"], language: :json)
  end

  def test_cache_evicts_the_least_recently_used_tree
    cache = Textbringer::TreeSitterAdapter::InjectedTreeCache
    parses_while_highlighting(Array.new(cache::MAX_ENTRIES) { |i| "SELECT #{i}" })
    assert_equal 0, parses_while_highlighting(["SELECT 0"])
    parses_while_highlighting(["SELECT new"])

    assert_equal cache::MAX_ENTRIES, cache.size
    assert_equal 0, parses_while_highlighting(["SELECT 0"])
    assert_equal 1, parses_while_highlighting(["SELECT 1"])
  end

  def test_cache_is_bounded_by_total_text_size
    cache = Textbringer::TreeSitterAdapter::InjectedTreeCache
    3.times { |i| cache.fetch(:sql, i.to_s * (cache::MAX_BYTES / 2)) { :tree } }
    assert_equal 2, cache.size
    cache.fetch(:sql, "x" * (cache::MAX_BYTES + 1)) { :tree }
    assert_equal 1, cache.size
  end

  def test_failed_parse_is_retried
    cache = Textbringer::TreeSitterAdapter::InjectedTreeCache
    assert_nil cache.fetch(:sql, "SELECT") { nil }
    assert_equal :tree, cache.fetch(:sql, "SELECT") { :tree }
    assert_equal :tree, cache.fetch(:sql, "SELECT") { flunk "should be cached" }
  end

  def test_combined_ranges_are_part_of_the_cache_key
    cache = Textbringer::TreeSitterAdapter::InjectedTreeCache
    cache.fetch(:html, "abcd", [[0, 1]]) { :first }
    assert_equal :second, cache.fetch(:html, "abcd", [[0, 2]]) { :second }
  end
end
