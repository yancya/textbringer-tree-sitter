# frozen_string_literal: true

module UnbundledEnv
  # Returns an env hash for Open3/Process.spawn that clears Bundler and Ruby
  # startup environment variables so child Ruby processes run without Bundler
  # even when the test suite runs under `bundle exec`.
  #
  # RubyGems reloads Bundler from BUNDLER_SETUP even when RUBYOPT is unset, and
  # RUBYLIB / BUNDLE_* / BUNDLER_* can still leak Bundler state into children.
  def unbundled_env(extra = {})
    env = {
      "RUBYOPT" => nil,
      "RUBYLIB" => nil,
      "BUNDLER_SETUP" => nil,
      "BUNDLER_VERSION" => nil,
      "BUNDLE_GEMFILE" => nil,
      "BUNDLE_BIN_PATH" => nil,
      "BUNDLE_LOCKFILE" => nil,
    }
    ENV.each_key do |key|
      env[key] = nil if key.start_with?("BUNDLE_", "BUNDLER_")
    end
    env.merge(extra)
  end
end
