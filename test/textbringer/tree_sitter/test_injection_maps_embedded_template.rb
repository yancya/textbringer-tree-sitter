# frozen_string_literal: true

require "test_helper"
require "textbringer/tree_sitter/injection_maps"

class InjectionMapsEmbeddedTemplateTest < Minitest::Test
  def setup
    Textbringer::TreeSitter::InjectionMaps.clear
  end

  def entries
    Textbringer::TreeSitter::InjectionMaps.for(:"embedded-template")
  end

  def test_registers_embedded_template_injections_and_aliases
    refute_nil entries
    assert_equal entries, Textbringer::TreeSitter::InjectionMaps.for(:embedded_template)
    assert_equal entries, Textbringer::TreeSitter::InjectionMaps.for(:erb)
  end

  def test_directive_injects_ruby_combined_with_join_newline
    entry = entries.find { |e| e[:node_type] == :directive }
    assert_equal :code, entry[:content]
    assert_equal :ruby, entry[:language]
    assert_equal :join_newline, entry[:combine]
  end

  def test_output_directive_injects_ruby_combined_with_join_newline
    entry = entries.find { |e| e[:node_type] == :output_directive }
    assert_equal :code, entry[:content]
    assert_equal :ruby, entry[:language]
    assert_equal :join_newline, entry[:combine]
  end

  def test_content_self_injects_html_combined_with_ranges
    entry = entries.find { |e| e[:node_type] == :content }
    assert_equal :content, entry[:content]
    assert_equal :html, entry[:language]
    assert_equal :ranges, entry[:combine]
  end

  def test_graphql_directive_is_not_injected_as_ruby
    assert_nil entries.find { |e| e[:node_type] == :graphql_directive }
  end
end
