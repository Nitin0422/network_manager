# frozen_string_literal: true

module NetworkManager
  # A connection profile that is currently active (or activating) on a device.
  # Obtained from {Client#active_connections} and {Client#primary_connection}.
  class ActiveConnection < DBusObject
    dbus_interface "org.freedesktop.NetworkManager.Connection.Active"

    # @!method id
    #   @return [String] the profile's name
    dbus_property :id, "Id"

    # @!method uuid
    #   @return [String] the profile's UUID
    dbus_property :uuid, "Uuid"

    # @!method type
    #   @return [String] the profile's connection type, e.g. "802-11-wireless"
    dbus_property :type, "Type"

    # @!method state
    #   @return [Symbol, Integer] e.g. +:activated+ (see {Enums::ACTIVE_CONNECTION_STATE})
    dbus_property(:state, "State") { |value| Enums.symbol(Enums::ACTIVE_CONNECTION_STATE, value) }

    # @!method default?
    #   @return [Boolean] whether this connection owns the default IPv4 route
    dbus_property :default?, "Default"
  end
end
