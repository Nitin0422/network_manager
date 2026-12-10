# frozen_string_literal: true

# Joins a Wi-Fi network:
#
#   ruby -Ilib examples/wifi_connect.rb "Network name"
#
# Asks for the password if the network isn't known yet.

require "io/console"
require "network_manager"

ssid = ARGV.first or abort "usage: #{$PROGRAM_NAME} SSID"
nm = NetworkManager.connect

begin
  active = nm.wifi.connect(ssid)
rescue NetworkManager::ActivationFailed => e
  abort "Could not connect: #{e.message}" unless e.reason == :no_secrets

  password = IO.console.getpass("Password for #{ssid}: ")
  begin
    active = nm.wifi.connect(ssid, password: password)
  rescue NetworkManager::Error => error
    abort "Could not connect: #{error.message}"
  end
rescue NetworkManager::Error => e
  abort "Could not connect: #{e.message}"
end

puts "Connected to #{active.id}: #{active.ip4_config&.addresses&.join(", ")}"
