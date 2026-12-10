# frozen_string_literal: true

require_relative "lib/network_manager/version"

Gem::Specification.new do |spec|
  spec.name = "network_manager"
  spec.version = NetworkManager::VERSION
  spec.authors = ["Nitin Tandukar"]
  spec.email = ["nitin.tandukar0422@gmail.com"]

  spec.summary = "Idiomatic Ruby interface to Linux NetworkManager over D-Bus."
  spec.description = "Control and monitor Linux networking from Ruby: inspect devices and " \
    "connectivity, manage connection profiles, scan and join Wi-Fi networks, and subscribe " \
    "to NetworkManager state changes via its D-Bus API."
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"

  spec.homepage = "https://github.com/Nitin0422/network_manager"
  spec.metadata = {
    "source_code_uri" => "#{spec.homepage}/tree/v#{spec.version}",
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "documentation_uri" => "https://rubydoc.info/gems/network_manager/#{spec.version}",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir["lib/**/*.rb", "LICENSE.txt", "README.md", "CHANGELOG.md", "docs/SETTINGS.md", ".yardopts"]
  spec.require_paths = ["lib"]

  spec.add_dependency "ruby-dbus", "~> 0.25"
end
