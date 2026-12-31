# frozen_string_literal: true

require_relative "tree_sitter_config"
require_relative "tree_sitter/node_maps"
require_relative "tree_sitter/injection_maps"

module Textbringer
  module TreeSitterAdapter
    # Emacs-style 4-level highlighting
    HIGHLIGHT_LEVELS = [
      %i[comment string],                    # Level 1: minimal
      %i[keyword type constant],             # Level 2: basic
      %i[function_name variable number property], # Level 3: standard (default)
      %i[operator punctuation builtin]       # Level 4: everything
    ].freeze

    module ClassMethods
      def use_tree_sitter(language)
        @tree_sitter_language = language
        @tree_sitter_enabled = true

        # Use prepend to take priority over existing highlight
        prepend InstanceMethods

        define_method(:tree_sitter_language) do
          language
        end
      end

      def tree_sitter_enabled=(value)
        @tree_sitter_enabled = value
      end

      def tree_sitter_enabled?
        @tree_sitter_enabled
      end

      attr_reader :tree_sitter_language
    end

    def self.debug?
      ENV["TEXTBRINGER_TREE_SITTER_DEBUG"] == "1"
    end

    module InstanceMethods
      def highlight(ctx)
        return super(ctx) unless self.class.tree_sitter_enabled?

        return unless can_highlight?

        parser = get_parser
        return super(ctx) unless parser

        # Same logic as textbringer core: use base_pos as the reference point
        base_pos = buffer.point_min
        buffer_text = buffer.to_s

        # Incremental parsing: reuse previous Tree if content unchanged
        old_tree = get_cached_tree(buffer, buffer_text)
        tree = parser.parse_string(old_tree, buffer_text)
        return super(ctx) unless tree

        # Cache the new Tree
        cache_tree(buffer, tree, buffer_text)

        if TreeSitterAdapter.debug?
          File.open("/tmp/tree_sitter_debug.log", "a") do |f|
            f.puts "[#{Time.now}] highlight"
            f.puts "  base_pos=#{base_pos} buffer.bytesize=#{buffer_text.bytesize}"
            f.puts "  incremental_parse=#{!old_tree.nil?}"
          end
        end

        highlight_count = 0
        node_map = TreeSitter::NodeMaps.for(tree_sitter_language)
        visit_node(tree.root_node, node_map) do |node, start_byte, end_byte|
          face_name = node_type_to_face(node.type.to_sym)
          next unless face_name
          face = Face[face_name]
          next unless face

          # Both Tree-sitter and Textbringer use byte offsets
          ctx.highlight(base_pos + start_byte, base_pos + end_byte, face)
          highlight_count += 1
        end

        highlight_injections(ctx, tree.root_node, buffer_text, base_pos)

        if TreeSitterAdapter.debug?
          File.open("/tmp/tree_sitter_debug.log", "a") do |f|
            f.puts "  total_highlights=#{highlight_count}"
          end
        end
      end

      private

      def get_cached_tree(buffer, buffer_text)
        @tree_cache ||= {}

        buffer_id = buffer.object_id
        cached = @tree_cache[buffer_id]

        if cached && cached[:language] == tree_sitter_language && cached[:content_hash] == buffer_text.hash
          # LRU refresh: delete and re-insert to move to the end
          @tree_cache.delete(buffer_id)
          @tree_cache[buffer_id] = cached
          cached[:tree]
        else
          # Content changed or no cache -> full reparse
          @tree_cache.delete(buffer_id)
          nil
        end
      end

      def cache_tree(buffer, tree, buffer_text)
        @tree_cache ||= {}

        buffer_id = buffer.object_id

        # Delete existing entry and re-insert (LRU order update)
        @tree_cache.delete(buffer_id)
        @tree_cache[buffer_id] = {
          language: tree_sitter_language,
          tree: tree,
          content_hash: buffer_text.hash
        }

        # LRU eviction
        @tree_cache.shift if @tree_cache.size > 10
      end

      def can_highlight?
        # Same check as textbringer core: use @@has_colors
        return false unless Window.class_variable_get(:@@has_colors)
        return false if CONFIG[:syntax_highlight] == false

        true
      end

      def get_parser
        @parser ||= begin
          return nil unless TreeSitterConfig.parser_available?(tree_sitter_language)
          return nil unless defined?(::TreeSitter)

          parser_path = TreeSitterConfig.parser_path(tree_sitter_language)
          # Normalize language name for TreeSitter::Language.load
          normalized = TreeSitter::LanguageAliases.normalize(tree_sitter_language)
          language = ::TreeSitter::Language.load(
            normalized,
            parser_path
          )

          parser = ::TreeSitter::Parser.new
          parser.language = language
          parser
        rescue LoadError, ::TreeSitter::TreeSitterError, ::TreeSitter::LanguageLoadError
          nil
        end
      end

      # +painted+ tracks the range most recently handed to the block with an
      # enabled face. Textbringer's highlight model is flat (the end of any
      # range turns the colour off, even inside an enclosing range), so that
      # range is the only one still in effect while walking in document order.
      def visit_node(node, node_map = nil, covered_face: nil, painted: { face: nil, end_byte: 0 }, &block)
        my_face = node_map&.[](node.type.to_sym)

        if node.child_count == 0
          # Leaf node: skip yield only while the parent's range with the same
          # face is still in effect. Once a sibling with another face has been
          # painted, the parent no longer covers this leaf.
          still_covered = my_face && my_face == covered_face &&
            painted[:face] == my_face && node.start_byte < painted[:end_byte]
          yield_node(node, my_face, painted, &block) unless still_covered
        else
          # Non-leaf node: yield if in node_map and face differs from parent
          if my_face && my_face != covered_face
            yield_node(node, my_face, painted, &block)
          end
          # Recurse into children (propagate this node's face)
          child_covered = my_face || covered_face
          node.child_count.times do |i|
            child = node.child(i)
            visit_node(child, node_map, covered_face: child_covered, painted: painted, &block) if child
          end
        end
      end

      def yield_node(node, face, painted)
        yield node, node.start_byte, node.end_byte
        return unless face && enabled_faces.include?(face)

        painted[:face] = face
        painted[:end_byte] = node.end_byte
      end

      def node_type_to_face(node_type)
        node_map = TreeSitter::NodeMaps.for(tree_sitter_language)
        return nil unless node_map

        face = node_map[node_type]
        return nil unless face
        return nil unless enabled_faces.include?(face)

        face
      end

      def enabled_faces
        # Custom feature settings take priority
        if CONFIG[:tree_sitter_enabled_features]
          return CONFIG[:tree_sitter_enabled_features]
        end

        # Level-based control
        level = CONFIG[:tree_sitter_highlight_level] || 3
        HIGHLIGHT_LEVELS.take(level).flatten
      end

      # Highlights embedded-language regions (e.g. SQL in a Ruby heredoc).
      # Depth is intentionally limited to 1: the injected tree is never
      # scanned for further injections of its own.
      def highlight_injections(ctx, root_node, source, base_pos)
        return unless CONFIG.fetch(:tree_sitter_injection, true)

        injections = TreeSitter::InjectionMaps.for(tree_sitter_language)
        return unless injections

        walk_for_injections(root_node, injections) do |host_node, entry|
          highlight_single_injection(ctx, host_node, entry, source, base_pos)
        end
      end

      def walk_for_injections(node, injections, &block)
        injections.each do |entry|
          block.call(node, entry) if node.type.to_sym == entry[:node_type]
        end

        node.child_count.times do |i|
          child = node.child(i)
          walk_for_injections(child, injections, &block) if child
        end
      end

      # Placeholder byte for the parts of a host node that are not injected
      # content (e.g. #{...} between heredoc_content segments). An
      # identifier-like run keeps the embedded code well-formed
      # ("FROM #{table} WHERE" parses as "FROM xxxxxxxx WHERE").
      INJECTION_GAP_MASK = "x"

      def highlight_single_injection(ctx, host_node, entry, source, base_pos)
        content_nodes = find_children_by_type(host_node, entry[:content])
        return if content_nodes.empty?

        language = resolve_injection_language(entry[:language], host_node, source)
        return unless language

        parser = get_injected_parser(language)
        return unless parser

        text, gaps = injected_text(content_nodes, source)
        return unless text

        injected_tree = parser.parse_string(nil, text)
        return unless injected_tree

        # text has the same byte length as the host span it was built from,
        # so injected offsets map back by adding the span's start.
        span_start = content_nodes.first.start_byte
        node_map = TreeSitter::NodeMaps.for(language)
        visit_node(injected_tree.root_node, node_map) do |node, start_byte, end_byte|
          next if gaps.any? { |gap_start, gap_end| start_byte < gap_end && gap_start < end_byte }

          face_name = node_type_to_face_for(language, node.type.to_sym)
          next unless face_name
          face = Face[face_name]
          next unless face

          ctx.highlight(
            base_pos + span_start + start_byte,
            base_pos + span_start + end_byte,
            face
          )
        end
      end

      # Direct children only (matches the heredoc_body/heredoc_content shape).
      def find_children_by_type(node, type)
        children = []
        node.child_count.times do |i|
          child = node.child(i)
          children << child if child && child.type.to_sym == type
        end
        children
      end

      # Joins the content segments into one text, replacing whatever lies
      # between them with INJECTION_GAP_MASK. Returns [text, gaps], where
      # gaps are [start, end) byte ranges relative to the text.
      def injected_text(content_nodes, source)
        span_start = content_nodes.first.start_byte
        text = +""
        gaps = []
        previous_end = span_start

        content_nodes.each do |node|
          if node.start_byte > previous_end
            gaps << [previous_end - span_start, node.start_byte - span_start]
            text << (INJECTION_GAP_MASK * (node.start_byte - previous_end))
          end
          segment = source.byteslice(node.start_byte, node.end_byte - node.start_byte)
          return nil unless segment

          text << segment
          previous_end = node.end_byte
        end

        [text, gaps]
      end

      def resolve_injection_language(language_spec, host_node, source)
        language_spec.respond_to?(:call) ? language_spec.call(host_node, source) : language_spec
      end

      def get_injected_parser(language)
        @injected_parsers ||= {}
        return @injected_parsers[language] if @injected_parsers.key?(language)

        parser = load_injected_parser(language)
        if !parser && TreeSitterAdapter.debug?
          File.open("/tmp/tree_sitter_debug.log", "a") do |f|
            f.puts "  injected parser unavailable: #{language.to_s.dump}"
          end
        end
        @injected_parsers[language] = parser
      end

      def load_injected_parser(language)
        return nil unless TreeSitterConfig.parser_available?(language)
        return nil unless defined?(::TreeSitter)

        parser_path = TreeSitterConfig.parser_path(language)
        normalized = TreeSitter::LanguageAliases.normalize(language)
        ts_language = ::TreeSitter::Language.load(normalized, parser_path)

        parser = ::TreeSitter::Parser.new
        parser.language = ts_language
        parser
      rescue LoadError, ::TreeSitter::TreeSitterError, ::TreeSitter::LanguageLoadError
        nil
      end

      def node_type_to_face_for(language, node_type)
        node_map = TreeSitter::NodeMaps.for(language)
        return nil unless node_map

        face = node_map[node_type]
        return nil unless face
        return nil unless enabled_faces.include?(face)

        face
      end

    end
  end
end
