# frozen_string_literal: true

module NetworkManager
  class Device
    # A Wi-Fi device. Scanning and access points arrive in Task 14.
    class Wireless < Device
      # D-Bus interface with the Wi-Fi-specific properties.
      WIRELESS = "org.freedesktop.NetworkManager.Device.Wireless"

      # @!method mode
      #   @return [Symbol, Integer] e.g. +:infrastructure+, +:ap+ (see {Enums::WIFI_MODE})
      dbus_property(:mode, "Mode", interface: WIRELESS) { |value| Enums.symbol(Enums::WIFI_MODE, value) }

      # @!method bitrate
      #   @return [Integer] current bit rate in kb/s
      dbus_property :bitrate, "Bitrate", interface: WIRELESS

      # @!method permanent_hw_address
      #   @return [String] factory MAC address
      dbus_property :permanent_hw_address, "PermHwAddress", interface: WIRELESS

      CLASS_BY_TYPE[:wifi] = self
    end
  end
end
