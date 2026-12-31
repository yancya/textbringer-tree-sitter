# frozen_string_literal: true

module Textbringer
  module TreeSitter
    # Guesses a face from a node type name. Used for generated node maps and
    # for suggestions on new upstream nodes; results need human review.
    module FaceGuesser
      def self.guess(node_name)
        name = node_name.to_s.downcase
        case name
        when /comment/
          :comment
        when /string|heredoc|char_literal|template_string/
          :string
        when /number|integer|float|decimal|numeric/
          :number
        when /\b(if|else|elsif|unless|case|when|while|until|for|do|end|begin|rescue|ensure|return|yield|break|next|redo|retry|raise|class|module|def|alias|defined|super|self|nil|true|false|and|or|not|in|fn|func|function|let|const|var|import|export|from|as|try|catch|finally|throw|async|await|match|loop|struct|enum|impl|trait|pub|mut|ref|use|mod|crate|where|type|interface|package|extends|implements|static|final|abstract|native|synchronized|volatile|transient|new|this|instanceof|goto|switch|default|continue|assert|with|pass|lambda|nonlocal|global|del|except|exec|print|elif|is)\b/
          :keyword
        when /keyword|reserved/
          :keyword
        when /constant|boolean/
          :constant
        when /function_name|method_name|call|invocation/
          :function_name
        when /type|class_name|struct_name|interface_name/
          :type
        when /variable|identifier|name/
          :variable
        when /operator|binary_op|unary_op/
          :operator
        when /punctuation|delimiter|bracket|paren|brace/
          :punctuation
        when /marker|heading|header/
          :keyword
        else
          nil
        end
      end
    end
  end
end
