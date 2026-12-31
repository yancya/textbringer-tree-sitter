# frozen_string_literal: true

module Textbringer
  module TreeSitter
    module InjectionMaps
      # ERB (Faveod's embedded-template grammar): Ruby code inside <% %> /
      # <%= %>, HTML everywhere else.
      #
      # - Ruby (`code` inside `directive` / `output_directive`) is combined
      #   with `combine: :join_newline` so multi-tag control flow
      #   (`<% if %>...<% elsif %>...<% else %>...<% end %>`) parses as one
      #   Ruby program without `<% # comment %>` swallowing the next tag.
      # - HTML (`content` self-injection) is combined with `combine: :ranges`
      #   via `Parser#included_ranges=` so HTML tags/attributes split across
      #   ERB tags (`<a href="<%= url %>" class="<%= cls %>">`) parse intact.
      # - `graphql_directive` is intentionally excluded because its `code`
      #   child is GraphQL, not Ruby.
      EMBEDDED_TEMPLATE = [
        { node_type: :directive,        content: :code,    language: :ruby, combine: :join_newline },
        { node_type: :output_directive, content: :code,    language: :ruby, combine: :join_newline },
        { node_type: :content,          content: :content, language: :html, combine: :ranges }
      ].freeze
    end
  end
end
