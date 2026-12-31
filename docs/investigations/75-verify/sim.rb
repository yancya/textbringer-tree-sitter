# Usage: HOME=<scratch home> ruby -Ilib sim.rb <sample.lua> [level]
# Loads the real textbringer gem + this checkout's plugin, defines the cookbook LuaMode,
# runs Mode#highlight and replays Textbringer's flat highlight_on/off like Window#redisplay.
require "textbringer"
include Textbringer
Window.class_variable_set(:@@has_colors, true)
# headless: Face.define calls Curses.init_pair / color_pair; stub them so no terminal is needed
Curses.define_singleton_method(:init_pair) { |*| true }
Curses.define_singleton_method(:color_pair) { |*| 0 }
load File.join($LOAD_PATH.find { |p| File.exist?(File.join(p, "textbringer_plugin.rb")) }, "textbringer_plugin.rb")
CONFIG[:tree_sitter_highlight_level] = Integer(ARGV[1]) if ARGV[1]

module Textbringer
  class LuaMode < ProgrammingMode
    self.file_name_pattern = /\.lua$/i
    extend TreeSitterAdapter::ClassMethods
    use_tree_sitter :lua

    def indent_line
    end
  end
end

text = File.read(ARGV[0])
buffer = Buffer.new(text)
mode = LuaMode.new(buffer)
on = {}; off = {}
ctx = HighlightContext.new(buffer: buffer, highlight_start: 0, highlight_end: text.bytesize,
                           highlight_on: on, highlight_off: off)
mode.highlight(ctx)
abort "NO HIGHLIGHTS (fell back)" if on.empty?

cur = nil; runs = []
text.bytes.each_with_index do |b, i|
  cur = nil if off[i]
  cur = on[i].name if on[i]
  if runs.last && runs.last[0] == cur then runs.last[1] << b else runs << [cur, [b]] end
end
runs.each do |face, bytes|
  s = bytes.pack("C*").force_encoding("UTF-8")
  next if s.strip.empty?
  printf "  %-14s %s\n", face.inspect, s.inspect
end
