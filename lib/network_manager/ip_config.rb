# frozen_string_literal: true

require "ipaddr"

module NetworkManager
  # The IP configuration currently applied to a device ({Device#ip4_config},
  # {Device#ip6_config}).
  class IPConfig < DBusObject
    # @param bus [Bus]
    # @param path [String] object path of the configuration; "/" means none
    # @return [IPConfig, nil] nil when there is no configuration or it has no addresses
    def self.at(bus, path)
      return nil if path == "/"

      config = new(bus, path)
      config unless config.addresses.empty?
    end

    # @!method gateway
    #   @return [String, nil] the default gateway, if any
    dbus_property(:gateway, "Gateway") { |value| value unless value.to_s.empty? }

    # @!method domains
    #   @return [Array<String>] DNS domains of this configuration
    dbus_property :domains, "Domains"

    # @!method searches
    #   @return [Array<String>] DNS search domains
    dbus_property :searches, "Searches"

    # @return [Array<String>] addresses in "address/prefix" form, e.g. "10.0.0.5/24"
    def addresses
      read_property("AddressData").map { |entry| "#{entry["address"]}/#{entry["prefix"]}" }
    end

    # @return [Array<Hash>] routes, e.g. +{dest: "10.1.0.0/16", next_hop: "10.0.0.1", metric: 100}+
    def routes
      read_property("RouteData").map do |entry|
        route = {dest: "#{entry["dest"]}/#{entry["prefix"]}"}
        route[:next_hop] = entry["next-hop"] if entry.key?("next-hop")
        route[:metric] = entry["metric"] if entry.key?("metric")
        route[:table] = entry["table"] if entry.key?("table")
        route
      end
    end

    # IPv4 configuration of a device.
    class IPv4 < IPConfig
      dbus_interface "org.freedesktop.NetworkManager.IP4Config"

      # @return [Array<String>] DNS servers
      def dns
        read_property("NameserverData").map { |entry| entry["address"] }
      end
    end

    # IPv6 configuration of a device.
    class IPv6 < IPConfig
      dbus_interface "org.freedesktop.NetworkManager.IP6Config"

      # @return [Array<String>] DNS servers
      def dns
        read_property("Nameservers").map { |bytes| IPAddr.new_ntoh(bytes.pack("C*")).to_s }
      end
    end
  end
end
