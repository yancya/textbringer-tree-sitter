# frozen_string_literal: true

require "test_helper"
require "textbringer/tree_sitter/node_maps"

class NodeMapsEmbeddedTemplateTest < Minitest::Test
  def node_map
    Textbringer::TreeSitter::NodeMaps.for(:"embedded-template")
  end

  def test_lookup_supports_aliases
    assert_equal node_map, Textbringer::TreeSitter::NodeMaps.for(:embedded_template)
    assert_equal node_map, Textbringer::TreeSitter::NodeMaps.for(:erb)
  end

  def test_delimiters_mapped_to_keyword
    %i[
      <% <%= <%== <%|= <%|== <%_ <%| <%- <%% <%# <%graphql
      %> -%> _%> %%> =%>
    ].each do |delimiter|
      assert_equal :keyword, node_map[delimiter], "Expected #{delimiter.inspect} to map to :keyword"
    end
  end

  def test_comment_leaf_mapped_and_container_omitted
    assert_equal :comment, node_map[:comment]
    assert_nil node_map[:comment_directive],
      "comment_directive must be omitted so flat highlight model preserves comment body face"
  end

  def test_code_and_content_left_unmapped_for_injection
    # Highlighted via language injection instead (injection_maps/embedded_template.rb)
    assert_nil node_map[:code]
    assert_nil node_map[:content]
  end
end
