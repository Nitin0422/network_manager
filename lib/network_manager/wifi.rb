# frozen_string_literal: true

module NetworkManager
  # Wi-Fi across all wireless devices. Obtained from {Client#wifi}.
  class Wifi
    # A Wi-Fi network: the access points that share an SSID, strongest first.
    # A snapshot; get the current state with {Wifi#networks}.
    #
    # @!attribute [r] ssid
    #   @return [String] see {AccessPoint#ssid}
    # @!attribute [r] strength
    #   @return [Integer] signal quality of the strongest access point in percent
    # @!attribute [r] security
    #   @return [Symbol] of the strongest access point, see {AccessPoint#security}
    # @!attribute [r] access_points
    #   @return [Array<AccessPoint>]
    Network = Data.define(:ssid, :strength, :security, :access_points)

    # @api private
    # @param client [Client]
    def initialize(client)
      @client = client
    end

    # The networks in range as of the latest scan, strongest first. Hidden ones
    # are left out. NetworkManager scans from time to time; for current results,
    # call {Device::Wireless#scan} first.
    #
    #   nm.wifi.networks.each { |n| puts "#{n.ssid} #{n.strength}% #{n.security}" }
    #
    # @return [Array<Network>]
    def networks
      seen = devices.flat_map(&:access_points).filter_map { |access_point| read(access_point) }
      networks = seen.group_by(&:ssid).map do |ssid, same|
        same = same.sort_by { |entry| -entry.strength }
        Network.new(ssid: ssid, strength: same.first.strength, security: same.first.security,
          access_points: same.flat_map(&:access_points))
      end
      networks.sort_by { |network| -network.strength }
    end

    private

    def devices
      @client.devices.grep(Device::Wireless)
    end

    # One access point as a Network; nil if it is hidden or gone.
    def read(access_point)
      ssid = access_point.ssid or return
      Network.new(ssid: ssid, strength: access_point.strength, security: access_point.security, access_points: [access_point])
    rescue NotFound
      nil
    end
  end
end
