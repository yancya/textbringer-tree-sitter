#!/usr/bin/env ruby
# frozen_string_literal: true

# Appends commented-out face suggestions for new upstream node types to a
# bundled node map. Nodes that are already mapped or already suggested are
# skipped, so running it again does not change the file.
#
# Usage: append_node_map_suggestions.rb <language> <label> [<node_type>...]

require_relative "../lib/textbringer/tree_sitter/face_guesser"

# Names come from external repositories and are written into a Ruby file
NODE_NAME = /\A[A-Za-z0-9_?!-]+\z/
SUGGESTION = /^\s*#\s+([A-Za-z0-9_?!-]+)\s+(?:=>|\()/

language, label, *nodes = ARGV
abort "Usage: #{File.basename($PROGRAM_NAME)} <language> <label> [<node_type>...]" unless language && label

[language, label, *nodes].each do |name|
  abort "Error: invalid name: #{name.inspect}" unless name.match?(NODE_NAME)
end

path = "lib/textbringer/tree_sitter/node_maps/#{language}.rb"
abort "Error: node map not found: #{path}" unless File.exist?(path)

content = File.read(path, encoding: "UTF-8")
known = content.scan(/%i\[(.*?)\]/m).flat_map { |(list)| list.split } + content.scan(SUGGESTION).flatten
nodes = nodes.uniq - known

if nodes.empty?
  puts "#{language}: nothing new to suggest"
  exit
end

lines = nodes.map do |node|
  face = Textbringer::TreeSitter::FaceGuesser.guess(node)
  face ? "#   #{node} => :#{face}\n" : "#   #{node} (unmapped)\n"
end
File.write(path, "#{content.chomp}\n\n# NEW #{label} (auto-suggested, review before enabling):\n#{lines.join}")
puts "#{language}: added #{nodes.size} suggestion(s) to #{path}"
