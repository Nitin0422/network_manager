# frozen_string_literal: true

# Lists the saved profiles, then creates, changes and deletes a temporary one.
# The temporary profile is never activated or written to disk.
#
#   ruby -Ilib examples/profiles.rb

require "network_manager"

nm = NetworkManager.connect
nm.settings.connections.each do |connection|
  settings = connection.settings
  puts format("%-10s %s", settings.dig(:connection, :type), settings.dig(:connection, :id))
end

begin
  profile = nm.settings.add(
    type: :ethernet, id: "network_manager example", persist: false,
    connection: {autoconnect: false},
    ipv4: {addresses: ["192.0.2.10/24"], gateway: "192.0.2.1"}
  )
  puts "\nCreated #{profile.id.inspect} (#{profile.uuid})"

  profile.update(ipv4: {dns: ["192.0.2.1"]})
  puts "IPv4 settings: #{profile.settings[:ipv4]}"
rescue NetworkManager::PermissionDenied => e
  abort e.message
ensure
  if profile
    profile.delete
    puts "Deleted it again"
  end
end
