# frozen_string_literal: true

module NetworkManager
  # A connection profile that is currently active (or activating) on a device.
  # Obtained from {Client#activate}, {Client#active_connections} and
  # {Client#primary_connection}.
  #
  # NetworkManager removes the object soon after the connection is deactivated.
  # From then on {#state} is +:deactivated+ and the other readers raise {NotFound}.
  #
  # Events (see {DBusObject#on}):
  # - +:state_changed+ passes the new state and the reason, e.g. +:deactivated,
  #   :no_secrets+ (see {#state} and {Enums::ACTIVE_CONNECTION_STATE_REASON})
  class ActiveConnection < DBusObject
    dbus_interface "org.freedesktop.NetworkManager.Connection.Active"

    # @!method id
    #   @return [String] the profile's name
    dbus_property :id, "Id"

    # @!method uuid
    #   @return [String] the profile's UUID
    dbus_property :uuid, "Uuid"

    # @!method type
    #   @return [Symbol] the profile's type, e.g. +:ethernet+, +:wifi+ (same as {Connection#type})
    dbus_property(:type, "Type") { |value| SettingsTypes.fetch(:connection_type).decoder.call(value) }

    # @!method default?
    #   @return [Boolean] whether this connection owns the default IPv4 route
    dbus_property :default?, "Default"

    # @!method vpn?
    #   @return [Boolean] whether this is a VPN connection
    dbus_property :vpn?, "Vpn"

    # @!method devices
    #   @return [Array<Device>] the devices this connection uses
    dbus_property(:devices, "Devices") { |paths| paths.map { |path| Device.for(bus, path) } }

    # @!method connection
    #   @return [Connection, nil] the saved profile
    dbus_property(:connection, "Connection") { |path| Connection.new(bus, path) unless path == "/" }

    # @!method ip4_config
    #   @return [IPConfig::IPv4, nil] see {Device#ip4_config}, also about timing
    dbus_property(:ip4_config, "Ip4Config") { |path| IPConfig::IPv4.at(bus, path) }

    # @!method ip6_config
    #   @return [IPConfig::IPv6, nil] see {Device#ip4_config}, also about timing
    dbus_property(:ip6_config, "Ip6Config") { |path| IPConfig::IPv6.at(bus, path) }

    dbus_event(:state_changed, "StateChanged") do |state, reason|
      [Enums.symbol(Enums::ACTIVE_CONNECTION_STATE, state), Enums.symbol(Enums::ACTIVE_CONNECTION_STATE_REASON, reason)]
    end

    # @return [Symbol, Integer] e.g. +:activated+ (see {Enums::ACTIVE_CONNECTION_STATE})
    def state
      Enums.symbol(Enums::ACTIVE_CONNECTION_STATE, read_property("State"))
    rescue NotFound
      :deactivated
    end

    # Waits until the connection is up and its IP configuration can be read.
    # Works whether or not the event loop is running, also in event callbacks
    # (other callbacks have to wait meanwhile).
    #
    # The reason of a failure is only known if it happens during the wait. To
    # be sure not to miss it, use {Client#activate} with +wait: true+.
    #
    # @param timeout [Numeric, nil] seconds; nil waits forever
    # @return [self]
    # @raise [ActivationFailed] with a reason, e.g. +:no_secrets+ or
    #   +:ip_config_unavailable+ (see {Enums::DEVICE_STATE_REASON} and
    #   {Enums::ACTIVE_CONNECTION_STATE_REASON})
    # @raise [Timeout] NetworkManager is still trying; call {#deactivate} to give up
    def wait_until_activated(timeout: 30)
      ActivationWaiter.open(bus) { |waiter| waiter.wait(self, timeout: timeout) }
    end

    # Deactivates the connection. Returns before NetworkManager has finished;
    # {#state} becomes +:deactivated+.
    # @return [void]
    # @raise [InvalidState] it is not active any more
    # @raise [PermissionDenied]
    def deactivate
      bus.call(Client::PATH, Client.dbus_interface, "DeactivateConnection", "o", path)
      nil
    end
  end
end
