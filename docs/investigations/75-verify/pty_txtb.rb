# Usage: ruby pty_txtb.rb <home> <gem_path> <file> [keys-to-send-before-quit]
# Runs the real txtb in a pty (80x24), captures curses output, prints (SGR state, text) runs.
require "pty"; require "io/console"
home, gem_path, file, keys = ARGV
env = { "HOME" => home, "GEM_PATH" => gem_path, "GEM_HOME" => nil, "TERM" => "xterm-256color",
        "BUNDLE_GEMFILE" => nil, "RUBYOPT" => nil, "RUBYLIB" => nil, "LANG" => "en_US.UTF-8" }
txtb = File.join(File.dirname(RbConfig.ruby), "txtb")
out = +""
PTY.spawn(env, RbConfig.ruby, txtb, file) do |r, w, pid|
  r.winsize = [24, 80]
  rd = ->(sec) { t = Time.now + sec; while (left = t - Time.now) > 0; if IO.select([r], nil, nil, left) then out << r.read_nonblock(65536) end; end rescue nil }
  rd.(4)
  if keys
    out << "\n<<<KEYS>>>\n"; w.write(keys.gsub("\\r", "\r").gsub("\\t", "\t")); rd.(2)
  end
  (w.write("\x18\x03") rescue nil); rd.(1); (w.write("yes\r") rescue nil); rd.(1)
  Process.kill(:TERM, pid) rescue nil
end
File.binwrite(ENV["RAW_OUT"], out) if ENV["RAW_OUT"]
sgr = "0"; runs = []
out.scan(/\e\[([0-9;?]*)([A-Za-z])|\e[()][A-Z0-9]|\e[=>]|([^\e]+)/m) do |params, cmd, text|
  if cmd == "m" then (sgr = "fg=#{$1}" if params =~ /\A38;5;(\d+)\z/); sgr = "default" if params.empty?
  elsif cmd then runs << [nil, "\n"] if %w[H d].include?(cmd)
  elsif text then (runs.last && runs.last[0] == sgr) ? runs.last[1] << text : runs << [sgr, text.dup]
  end
end
runs.each { |s, t| next if s.nil? || t.strip.empty?; printf "  SGR[%-14s] %s\n", s, t.inspect }
