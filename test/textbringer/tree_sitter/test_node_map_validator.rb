# frozen_string_literal: true

require "test_helper"
require "textbringer/tree_sitter_config"
require "textbringer/tree_sitter/node_maps"

# Helper for testing NodeMap validation
module NodeMapValidator
  # Get available node types from a Language
  #
  # @param language_name [String, Symbol] language name
  # @param lib_path [String] path to the parser .dylib/.so file
  # @return [Set<String>] set of node types
  def self.available_node_types(language_name, lib_path)
    require "tree_sitter"
    require "set"

    return Set.new unless File.exist?(lib_path)

    symbol_name = Textbringer::TreeSitter::LanguageAliases.symbol_name(language_name)
    language = TreeSitter::Language.load(symbol_name, lib_path)
    count = language.symbol_count

    node_types = Set.new

    (0...count).each do |i|
      type = language.symbol_type(i)
      # regular symbols are named node types
      # anonymous symbols are literals like "def", "{", etc., but used for coloring
      # auxiliary symbols are internal helper nodes
      if type == :regular || type == :anonymous
        name = language.symbol_name(i)
        node_types.add(name)
      end
    end

    node_types
  end

  # Validate that a NodeMap does not contain node types absent from the grammar
  #
  # @param language [Symbol] language name
  # @param node_map [Hash] NodeMap
  # @param lib_path [String] path to the parser .dylib/.so file
  # @return [Hash] { valid: bool, invalid: Set<String> }
  def self.validate(language, node_map, lib_path)
    return { valid: true, invalid: Set.new, skipped: true } unless File.exist?(lib_path)

    valid_types = available_node_types(language, lib_path)
    defined_types = Set.new(node_map.keys.map(&:to_s))

    # Nodes present in NodeMap but absent from the grammar
    # These may be typos or outdated definitions
    invalid = defined_types - valid_types

    { valid: invalid.empty?, invalid: invalid, skipped: false }
  end
end

class NodeMapValidatorTest < Minitest::Test
  def parser_path(language)
    Textbringer::TreeSitterConfig.parser_path(language)
  end

  def test_ruby_node_map_validity
    skip "Parser not available on this platform" unless Textbringer::TreeSitterConfig.parser_available?("ruby")

    node_map = Textbringer::TreeSitter::NodeMaps::RUBY
    result = NodeMapValidator.validate(:ruby, node_map, parser_path("ruby"))

    skip "Parser not found" if result[:skipped]

    # Show details if invalid node types are found
    unless result[:valid]
      message = "Invalid node types found in RUBY NodeMap:\n"
      result[:invalid].sort.each { |type| message += "  - #{type}\n" }
      message += "\nThese node types do not exist in the Ruby grammar.\n"
      message += "They may be typos or deprecated. Consider removing them."
      flunk(message)
    end

    assert result[:valid], "All node types in RUBY NodeMap should exist in the grammar"
  end

  def test_hcl_node_map_validity
    skip "Parser not available on this platform" unless Textbringer::TreeSitterConfig.parser_available?("hcl")

    node_map = Textbringer::TreeSitter::NodeMaps::HCL
    result = NodeMapValidator.validate(:hcl, node_map, parser_path("hcl"))

    skip "Parser not found" if result[:skipped]

    unless result[:valid]
      message = "Invalid node types found in HCL NodeMap:\n"
      result[:invalid].sort.each { |type| message += "  - #{type}\n" }
      message += "\nThese node types do not exist in the HCL grammar.\n"
      message += "They may be typos or deprecated. Consider removing them."
      flunk(message)
    end

    assert result[:valid], "All node types in HCL NodeMap should exist in the grammar"
  end

  def test_bash_node_map_validity
    skip "Parser not available on this platform" unless Textbringer::TreeSitterConfig.parser_available?("bash")

    node_map = Textbringer::TreeSitter::NodeMaps::BASH
    result = NodeMapValidator.validate(:bash, node_map, parser_path("bash"))

    skip "Parser not found" if result[:skipped]

    unless result[:valid]
      message = "Invalid node types found in BASH NodeMap:\n"
      result[:invalid].sort.each { |type| message += "  - #{type}\n" }
      flunk(message)
    end

    assert result[:valid]
  end

  def test_python_node_map_validity
    skip "Parser not available on this platform" unless Textbringer::TreeSitterConfig.parser_available?("python")

    node_map = Textbringer::TreeSitter::NodeMaps::PYTHON
    result = NodeMapValidator.validate(:python, node_map, parser_path("python"))

    skip "Parser not found" if result[:skipped]

    unless result[:valid]
      message = "Invalid node types found in PYTHON NodeMap:\n"
      result[:invalid].sort.each { |type| message += "  - #{type}\n" }
      flunk(message)
    end

    assert result[:valid]
  end

  def test_javascript_node_map_validity
    skip "Parser not available on this platform" unless Textbringer::TreeSitterConfig.parser_available?("javascript")

    node_map = Textbringer::TreeSitter::NodeMaps::JAVASCRIPT
    result = NodeMapValidator.validate(:javascript, node_map, parser_path("javascript"))

    skip "Parser not found" if result[:skipped]

    unless result[:valid]
      message = "Invalid node types found in JAVASCRIPT NodeMap:\n"
      result[:invalid].sort.each { |type| message += "  - #{type}\n" }
      flunk(message)
    end

    assert result[:valid]
  end

  def test_embedded_template_node_map_validity
    skip "Parser not available on this platform" unless Textbringer::TreeSitterConfig.parser_available?("embedded-template")

    node_map = Textbringer::TreeSitter::NodeMaps::EMBEDDED_TEMPLATE
    result = NodeMapValidator.validate(:"embedded-template", node_map, parser_path("embedded-template"))

    skip "Parser not found" if result[:skipped]

    unless result[:valid]
      message = "Invalid node types found in EMBEDDED_TEMPLATE NodeMap:\n"
      result[:invalid].sort.each { |type| message += "  - #{type}\n" }
      flunk(message)
    end

    assert result[:valid]
  end

  def test_embedded_template_essential_nodes_exist
    skip "Parser not available" unless Textbringer::TreeSitterConfig.parser_available?("embedded-template")

    available = NodeMapValidator.available_node_types(:"embedded-template", parser_path("embedded-template"))
    skip "Parser not found" if available.empty?

    %w[template content directive output_directive code comment <% <%= %> <%# <%|= <%|== <%graphql].each do |node|
      assert available.include?(node), "Essential node '#{node}' should exist in embedded-template grammar"
    end
  end

  # Verify that essential node types for each language exist in the grammar
  def test_ruby_essential_nodes_exist
    skip "Parser not available" unless Textbringer::TreeSitterConfig.parser_available?("ruby")

    available = NodeMapValidator.available_node_types(:ruby, parser_path("ruby"))
    skip "Parser not found" if available.empty?

    # Node types that must exist in the Ruby grammar
    essential_nodes = %w[
      comment
      string
      identifier
      integer
      method
      class
      module
      if
      for
      while
    ]

    essential_nodes.each do |node|
      assert available.include?(node), "Essential node '#{node}' should exist in Ruby grammar"
    end
  end

  def test_hcl_essential_nodes_exist
    skip "Parser not available" unless Textbringer::TreeSitterConfig.parser_available?("hcl")

    available = NodeMapValidator.available_node_types(:hcl, parser_path("hcl"))
    skip "Parser not found" if available.empty?

    # Node types that must exist in the HCL grammar
    essential_nodes = %w[
      comment
      identifier
      function_call
      attribute
      block
      for_expr
      numeric_literal
    ]

    essential_nodes.each do |node|
      assert available.include?(node), "Essential node '#{node}' should exist in HCL grammar"
    end
  end

  # Test distinction between anonymous nodes and named nodes
  def test_anonymous_vs_named_nodes
    skip "Parser not available" unless Textbringer::TreeSitterConfig.parser_available?("ruby")

    lib_path = parser_path("ruby")
    skip "Parser not found" unless File.exist?(lib_path)

    require "tree_sitter"
    language = TreeSitter::Language.load("ruby", lib_path)

    # "def" is an anonymous symbol (symbol_type == :anonymous)
    # "method" is a regular symbol (symbol_type == :regular)

    def_found = false
    method_found = false

    (0...language.symbol_count).each do |i|
      name = language.symbol_name(i)
      type = language.symbol_type(i)

      if name == "def"
        def_found = true
        assert_equal :anonymous, type, "'def' should be an anonymous symbol"
      elsif name == "method"
        method_found = true
        assert_equal :regular, type, "'method' should be a regular symbol"
      end
    end

    assert def_found, "'def' symbol should exist"
    assert method_found, "'method' symbol should exist"
  end
end
