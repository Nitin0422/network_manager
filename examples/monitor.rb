# frozen_string_literal: true

# Prints what happens to the network until you press Ctrl-C:
#
#   ruby -Ilib examples/monitor.rb

require "network_manager"

$stdout.sync = true
nm = NetworkManager.connect
names = {} # a removed device can't be asked for its name any more

watch = lambda do |device|
  name = names[device] = device.interface
  device.on(:state_changed) { |new, old, reason| puts "#{name}: #{old} -> #{new} (#{reason})" }
end

nm.devices.each(&watch)
nm.on(:device_added) do |device|
  watch.call(device)
  puts "#{names[device]}: added"
end
nm.on(:device_removed) { |device| puts "#{names.delete(device)}: removed" }
nm.on(:state_changed) { |state| puts "network: #{state}" }
nm.on(:connectivity_changed) { |connectivity| puts "connectivity: #{connectivity}" }
nm.settings.on(:connection_added) { |connection| puts "profile added: #{connection.id}" }

trap("INT") { nm.stop }
puts "Watching #{names.size} devices. Press Ctrl-C to stop."
nm.run
