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

  # TODO(T17): set homepage, source_code_uri, changelog_uri, documentation_uri once the GitHub repo exists.
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*.rb", "LICENSE.txt", "README.md", "CHANGELOG.md"]
  spec.require_paths = ["lib"]

  spec.add_dependency "ruby-dbus", "~> 0.25"
end
