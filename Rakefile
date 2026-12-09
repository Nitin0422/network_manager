# frozen_string_literal: true

require "bundler/gem_tasks"
require "rake/testtask"
require "standard/rake"

# Unit tests: run without a NetworkManager daemon.
Rake::TestTask.new(:test) do |t|
  t.libs << "test" << "lib"
  t.test_files = FileList["test/**/*_test.rb"].exclude("test/integration/**/*")
  t.warning = true
end

namespace :test do
  # Integration tests: require a running NetworkManager and the harness from
  # bin/setup-integration. See docs/TESTING.md.
  Rake::TestTask.new(:integration) do |t|
    t.libs << "test" << "lib"
    t.test_files = FileList["test/integration/**/*_test.rb"]
    t.warning = true
  end
end

task default: %i[standard test]
