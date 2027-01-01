# frozen_string_literal: true

# Usage: bundle exec ruby -Ilib:test docs/investigations/77-verify/sim.rb
#
# Replays highlight_on/highlight_off in the order Window#redisplay does and
# prints which face each run of bytes ends up with, then times a highlight
# pass with the injected-tree cache cold, warm and with injection turned off.
# Needs the ruby, sql, html, json and embedded-template parsers.
require "test_helper"
require "textbringer/tree_sitter_config"
require "textbringer/tree_sitter/node_maps"
require "textbringer/tree_sitter/injection_maps"
require "textbringer/tree_sitter_adapter"
require "tree_sitter"

include Textbringer

Face.clear_all
CONFIG.clear
TreeSitterConfig.define_default_faces

def build_mode(language)
  mode_class = Class.new(Mode)
  mode_class.extend(TreeSitterAdapter::ClassMethods)
  mode_class.use_tree_sitter(language)
  mode_class.new
end

def highlight(mode, source)
  buffer = MockBuffer.new
  buffer.mode = mode
  buffer.content = source
  ctx = HighlightContext.new(buffer: buffer, highlight_start: 0, highlight_end: source.bytesize,
                             highlight_on: {}, highlight_off: {})
  mode.highlight(ctx)
  ctx
end

def show(title, mode, source)
  ctx = highlight(mode, source)
  current = nil
  faces = Array.new(source.bytesize) do |offset|
    current = nil if ctx.highlight_off[offset]
    face = ctx.highlight_on[offset]
    current = face.name if face
    current
  end

  puts "## #{title}"
  from = 0
  while from < source.bytesize
    to = from
    to += 1 while to < source.bytesize && faces[to] == faces[from]
    puts format("  %-10s %s", faces[from].inspect, source.byteslice(from, to - from).inspect)
    from = to
  end
end

def median_ms(runs)
  Array.new(runs) {
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000
  }.sort[runs / 2]
end

ruby = build_mode(:ruby)
erb = build_mode(:"embedded-template")

show "heredoc: SQL", ruby, "q = <<~SQL\n  SELECT name FROM users WHERE id = 1\nSQL\nputs q\n"
show "heredoc: SQL ending in an interpolation", ruby, "q = <<~SQL\n" '  SELECT 1 FROM #{t}' "\nSQL\n"
show "heredoc: HTML", ruby, "h = <<~HTML\n  <p class=\"x\">hi</p>\nHTML\n"
show "heredoc: HTML with interpolation", ruby,
     "h = <<~HTML\n" '  <p class="#{c}">#{body} tail</p>' "\n  <b>x</b>\nHTML\n"
show "heredoc: JSON", ruby, "j = <<~JSON\n  {\"a\": true, \"b\": null, \"c\": 1}\nJSON\n"
show "heredoc: JSON with interpolation", ruby, "j = <<~JSON\n" '  {"a": #{v}, "b": 2}' "\nJSON\n"
show "heredoc: unknown tag", ruby, "s = <<~EOS\n  plain\nEOS\n"
show "ERB", erb, "<p class=\"x\">hi <%= @name %></p>\n<% if a %>\n  <b>y</b>\n<% end %>\n"
show "ERB: YAML outside the tags (database.yml.erb)", erb,
     "production:\n  host: <%= ENV['H'] %>\n  port: 5432\n"

CONFIG[:tree_sitter_injection] = false
show "injection off: heredoc", ruby, "q = <<~SQL\n  SELECT 1\nSQL\n"
show "injection off: ERB", erb, "<p>hi <%= @name %></p>\n"
CONFIG.delete(:tree_sitter_injection)

cache = TreeSitterAdapter::InjectedTreeCache
heredocs = ->(count) { (0...count).map { |i| "q#{i} = <<~SQL\n  SELECT c#{i} FROM t#{i} WHERE id = #{i}\nSQL\n" }.join }
erb_lines = (0...300).map { |i| "<% if a#{i} %><p class=\"c#{i}\"><%= v#{i} %></p><% end %>\n" }.join

puts "## highlight time, median of 15 passes"
[["50 different heredocs", ruby, heredocs.(50)],
 ["300 different heredocs", ruby, heredocs.(300)],
 ["300 lines of ERB", erb, erb_lines]].each do |name, mode, source|
  highlight(mode, source)
  cold = median_ms(15) { cache.clear; highlight(mode, source) }
  warm = median_ms(15) { highlight(mode, source) }
  entries = cache.size
  CONFIG[:tree_sitter_injection] = false
  off = median_ms(15) { highlight(mode, source) }
  CONFIG.delete(:tree_sitter_injection)
  puts format("  %-24s %6d bytes  cold %5.2f ms  warm %5.2f ms  injection off %5.2f ms  cached trees %d",
              name, source.bytesize, cold, warm, off, entries)
end
