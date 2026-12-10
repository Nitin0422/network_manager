# frozen_string_literal: true

module NetworkManager
  class Device
    # An Ethernet (or veth) device.
    class Wired < Device
      # D-Bus interface with the Ethernet-specific properties.
      WIRED = "org.freedesktop.NetworkManager.Device.Wired"

      # @!method speed
      #   @return [Integer] link speed in Mb/s (0 when unknown)
      dbus_property :speed, "Speed", interface: WIRED

      # @!method permanent_hw_address
      #   @return [String] factory MAC address
      dbus_property :permanent_hw_address, "PermHwAddress", interface: WIRED

      CLASS_BY_TYPE[:ethernet] = self
      CLASS_BY_TYPE[:veth] = self
    end
  end
end
