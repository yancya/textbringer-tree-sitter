# frozen_string_literal: true

module Textbringer
  module TreeSitter
    module NodeMaps
      # ERB (embedded-template) node map.
      # Only delimiters and comments are mapped here: `code` (Ruby) and
      # `content` (HTML) are highlighted via language injection
      # (see injection_maps/embedded_template.rb).
      #
      # `comment_directive` (the container wrapping `<%#`, `comment`, `%>`) is
      # intentionally omitted so Textbringer's flat highlight model does not
      # lose the `:comment` face on the comment body after `<%#` closes.
      EMBEDDED_TEMPLATE_FEATURES = {
        comment: %i[comment],
        keyword: %i[
          <%
          <%=
          <%==
          <%|=
          <%|==
          <%_
          <%|
          <%-
          <%%
          <%#
          <%graphql
          %>
          -%>
          _%>
          %%>
          =%>
        ]
      }.freeze

      EMBEDDED_TEMPLATE = EMBEDDED_TEMPLATE_FEATURES.flat_map { |face, nodes|
        nodes.map { |node| [node, face] }
      }.to_h.freeze
    end
  end
end
