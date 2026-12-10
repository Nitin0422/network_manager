# frozen_string_literal: true

module NetworkManager
  # A network interface known to NetworkManager. {Client#devices} returns
  # the matching subclass for each device: {Device::Wired} (Ethernet, veth),
  # {Device::Wireless} (Wi-Fi) or {Device::Generic} (everything else).
  class Device < DBusObject
    dbus_interface "org.freedesktop.NetworkManager.Device"

    # @!method interface
    #   @return [String] kernel interface name, e.g. "eth0"
    dbus_property :interface, "Interface"

    # @!method ip_interface
    #   @return [String] interface carrying IP traffic (differs for e.g. PPP)
    dbus_property :ip_interface, "IpInterface"

    # @!method driver
    #   @return [String] kernel driver name
    dbus_property :driver, "Driver"

    # @!method type
    #   @return [Symbol, Integer] e.g. +:ethernet+, +:wifi+ (see {Enums::DEVICE_TYPE})
    dbus_property(:type, "DeviceType") { |value| Enums.symbol(Enums::DEVICE_TYPE, value) }

    # @!method state
    #   @return [Symbol, Integer] e.g. +:activated+, +:disconnected+ (see {Enums::DEVICE_STATE})
    dbus_property(:state, "State") { |value| Enums.symbol(Enums::DEVICE_STATE, value) }

    # @!method state_reason
    #   @return [Symbol, Integer] why the device is in its current state, e.g.
    #     +:user_requested+ (see {Enums::DEVICE_STATE_REASON})
    dbus_property(:state_reason, "StateReason") { |(_state, reason)| Enums.symbol(Enums::DEVICE_STATE_REASON, reason) }

    # @!method managed?
    #   @return [Boolean] whether NetworkManager manages this device
    dbus_property :managed?, "Managed"

    # @!method autoconnect?
    #   @return [Boolean] whether NetworkManager may activate connections on it automatically
    dbus_property :autoconnect?, "Autoconnect"

    # @!method hw_address
    #   @return [String] current hardware (MAC) address
    dbus_property :hw_address, "HwAddress"

    # @!method mtu
    #   @return [Integer]
    dbus_property :mtu, "Mtu"

    # @!method active_connection
    #   @return [ActiveConnection, nil] the connection active on this device
    dbus_property(:active_connection, "ActiveConnection") { |path| ActiveConnection.new(bus, path) unless path == "/" }

    # @!method available_connections
    #   @return [Array<Connection>] saved profiles that could be activated on this device
    dbus_property(:available_connections, "AvailableConnections") { |paths| paths.map { |path| Connection.new(bus, path) } }

    # Maps device types to proxy classes; filled in by the subclasses.
    CLASS_BY_TYPE = {}

    # Builds the right subclass for the device at +path+.
    # @param bus [Bus]
    # @param path [String]
    # @return [Device]
    def self.for(bus, path)
      type = Enums.symbol(Enums::DEVICE_TYPE, bus.get_property(path, dbus_interface, "DeviceType"))
      CLASS_BY_TYPE.fetch(type, Generic).new(bus, path)
    end

    # @return [IPConfig::IPv4, nil] current IPv4 configuration, or nil when the
    #   device has no IPv4 address. Right after activation this can still be nil
    #   for a moment: NetworkManager publishes IP configuration shortly (up to a
    #   few hundred ms) after the device reports +:activated+.
    def ip4_config
      ip_config("Ip4Config", IPConfig::IPv4)
    end

    # @return [IPConfig::IPv6, nil] current IPv6 configuration, or nil when the
    #   device has no IPv6 address (see {#ip4_config} about timing)
    def ip6_config
      ip_config("Ip6Config", IPConfig::IPv6)
    end

    # Disconnects the device and blocks it from autoconnecting until a
    # connection is activated on it manually (or {#autoconnect=} is set).
    # @return [void]
    # @raise [InvalidState] if the device is not active
    def disconnect
      call_method("Disconnect")
      nil
    end

    # @param value [Boolean] let NetworkManager manage the device (or not)
    def managed=(value)
      write_property("Managed", "b", boolean!(value))
    end

    # @param value [Boolean] allow automatic activation on this device
    def autoconnect=(value)
      write_property("Autoconnect", "b", boolean!(value))
    end

    # @return [String]
    def inspect
      "#<#{self.class.name} #{interface} #{path}>"
    rescue Error
      super
    end

    private

    def ip_config(property, klass)
      config_path = read_property(property)
      return nil if config_path == "/"

      config = klass.new(bus, config_path)
      config.addresses.empty? ? nil : config
    end

    def boolean!(value)
      return value if value == true || value == false

      raise ArgumentError, "expected true or false, got #{value.inspect}"
    end
  end
end
