# frozen_string_literal: true

# Shows the state of the network and of every device:
#
#   ruby -Ilib examples/status.rb

require "network_manager"

nm = NetworkManager.connect
puts "NetworkManager #{nm.version}: #{nm.state}, connectivity: #{nm.connectivity}"
puts "Wi-Fi: #{nm.wifi.enabled? ? "on" : "off"}"
puts

nm.devices.each do |device|
  puts format("%-16s %-10s %-14s %s", device.interface, device.type, device.state, device.active_connection&.id)
  [device.ip4_config, device.ip6_config].compact.each do |config|
    puts "    addresses: #{config.addresses.join(", ")}"
    puts "    gateway:   #{config.gateway}" if config.gateway
    puts "    DNS:       #{config.dns.join(", ")}" if config.dns.any?
  end
end
