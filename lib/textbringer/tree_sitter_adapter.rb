# frozen_string_literal: true

require_relative "tree_sitter_config"
require_relative "tree_sitter/node_maps"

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

    end
  end
end
