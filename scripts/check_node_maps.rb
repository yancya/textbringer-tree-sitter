# frozen_string_literal: true

require "json"
require "fileutils"
require "open3"

GRAMMARS = {
  "bash" => "tree-sitter/tree-sitter-bash",
  "c" => "tree-sitter/tree-sitter-c",
  "csharp" => "tree-sitter/tree-sitter-c-sharp",
  "cobol" => "Faveod/tree-sitter-cobol",
  "groovy" => "tree-sitter-grammars/tree-sitter-groovy",
  "haml" => "tree-sitter-grammars/tree-sitter-haml",
  "hcl" => "mitchellh/tree-sitter-hcl",
  "html" => "tree-sitter/tree-sitter-html",
  "java" => "tree-sitter/tree-sitter-java",
  "javascript" => "tree-sitter/tree-sitter-javascript",
  "json" => "tree-sitter/tree-sitter-json",
  "pascal" => "Isopod/tree-sitter-pascal",
  "php" => "tree-sitter/tree-sitter-php",
  "python" => "tree-sitter/tree-sitter-python",
  "ruby" => "tree-sitter/tree-sitter-ruby",
  "rust" => "tree-sitter/tree-sitter-rust",
  "yaml" => "tree-sitter-grammars/tree-sitter-yaml"
}.freeze

def fetch_nodes(repo)
  %w[master main].each do |branch|
    url = "https://raw.githubusercontent.com/#{repo}/#{branch}/src/node-types.json"
    json, status = Open3.capture2("curl", "-fsL", "--max-time", "30", url)
    return JSON.parse(json) if status.success?
  end
  warn "Could not fetch node-types.json for #{repo}"
  nil
end

def leaf_names(nodes)
  nodes.filter_map do |node|
    next unless node["named"] == true && !node["children"]
    next unless (node["subtypes"] || []).empty? && (node["fields"] || {}).empty?

    name = node.fetch("type")
    next if name.start_with?("_")
    abort "Invalid upstream node name: #{name.inspect}" unless /\A[A-Za-z0-9_?!-]+\z/.match?(name)

    name
  end.uniq.sort
end

lang = ENV.fetch("SIMULATE_LANG", "")
input = ENV.fetch("SIMULATE_NODES", "")
languages = GRAMMARS.keys
unless lang.empty? && input.empty?
  unless GRAMMARS.key?(lang) && /\A[ A-Za-z0-9_?!-]+\z/.match?(input) && !input.strip.empty?
    abort "Invalid simulation: supply a known language and space-separated node names"
  end
  languages = [lang]
  simulated = input.split.map { |name| { "type" => name, "named" => true } }
end

FileUtils.mkdir_p("tmp/grammars")
fetched = 0
changed = []
report = +""
languages.each do |language|
  nodes = simulated || fetch_nodes(GRAMMARS.fetch(language))
  next unless nodes

  fetched += 1
  content = File.read("lib/textbringer/tree_sitter/node_maps/#{language}.rb")
  mapped = content.scan(/%i\[(.*?)\]/m).flat_map { |(list)| list.split }
  additions = leaf_names(nodes) - mapped
  puts "#{language}: #{additions.size} candidate(s)"
  next if additions.empty?

  changed << language
  list = additions.join("\n")
  File.write("tmp/grammars/#{language}-new-nodes.txt", "#{list}\n")
  report << "### #{language}\n\n#{additions.size} new node types found:\n```\n#{list}\n```\n\n"
end

abort "No grammars fetched" if fetched.zero?

File.write("tmp/grammars/changed.txt", changed.map { |name| "#{name}\n" }.join)
File.write("tmp/report.md", report)
File.open(ENV.fetch("GITHUB_OUTPUT", File::NULL), "a") { |out| out.puts "has_new_nodes=#{!report.empty?}" }
