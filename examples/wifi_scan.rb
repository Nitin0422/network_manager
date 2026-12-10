# frozen_string_literal: true

# Scans for Wi-Fi networks, which can take some 10 seconds per Wi-Fi device:
#
#   ruby -Ilib examples/wifi_scan.rb

require "network_manager"

nm = NetworkManager.connect
devices = nm.devices.grep(NetworkManager::Device::Wireless)
abort "There is no Wi-Fi device." if devices.empty?

devices.each do |device|
  warn "Scanning with #{device.interface}..."
  device.scan(timeout: 30)
rescue NetworkManager::Error => e
  warn "  skipped: #{e.message}"
end

nm.wifi.networks.each do |network|
  bands = network.access_points.filter_map(&:band).uniq.join(" ")
  puts format("%3d%%  %-10s  %-12s  %s", network.strength, network.security, bands, network.ssid)
end
