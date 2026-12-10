# frozen_string_literal: true

module NetworkManager
  # Entry point to NetworkManager: the root +/org/freedesktop/NetworkManager+
  # object. Create one with {NetworkManager.connect}.
  #
  # Events (see {DBusObject#on}):
  # - +:state_changed+ passes the new state, e.g. +:connected_global+ (see {#state})
  # - +:connectivity_changed+ passes the new connectivity, e.g. +:portal+ (see {#connectivity})
  # - +:device_added+ passes the {Device}
  # - +:device_removed+ passes the {Device}. It equals the {Device} obtained
  #   earlier, but don't read it: NetworkManager is dropping the object, so
  #   reading it normally raises {NotFound}.
  class Client < DBusObject
    # D-Bus object path of the NetworkManager root object.
    PATH = "/org/freedesktop/NetworkManager"

    # Oldest NetworkManager version this gem supports.
    MINIMUM_VERSION = Gem::Version.new("1.30")

    dbus_interface "org.freedesktop.NetworkManager"

    # Prefix of NetworkManager's polkit action names.
    ACTION_PREFIX = "org.freedesktop.NetworkManager."

    # @!method version
    #   @return [String] NetworkManager daemon version, e.g. "1.46.0"
    dbus_property :version, "Version"

    # @!method state
    #   @return [Symbol, Integer] overall networking state, e.g. +:connected_global+
    #     (see {Enums::STATE})
    dbus_property(:state, "State") { |value| Enums.symbol(Enums::STATE, value) }

    # @!method connectivity
    #   @return [Symbol, Integer] last known connectivity, e.g. +:full+, +:portal+
    #     (see {Enums::CONNECTIVITY})
    dbus_property(:connectivity, "Connectivity") { |value| Enums.symbol(Enums::CONNECTIVITY, value) }

    # @!method connectivity_check_enabled?
    #   @return [Boolean] whether NetworkManager periodically checks connectivity
    dbus_property :connectivity_check_enabled?, "ConnectivityCheckEnabled"

    # @!method networking_enabled?
    #   @return [Boolean] whether networking is enabled (see {#networking_enabled=})
    dbus_property :networking_enabled?, "NetworkingEnabled"

    # @!method wireless_enabled?
    #   @return [Boolean] whether the Wi-Fi radio is enabled in software
    dbus_property :wireless_enabled?, "WirelessEnabled"

    # @!method wireless_hardware_enabled?
    #   @return [Boolean] whether the Wi-Fi radio is enabled by its hardware switch
    dbus_property :wireless_hardware_enabled?, "WirelessHardwareEnabled"

    # @!method primary_connection
    #   @return [ActiveConnection, nil] the connection that owns the default route
    dbus_property(:primary_connection, "PrimaryConnection") { |path| ActiveConnection.new(bus, path) unless path == "/" }

    # @!method active_connections
    #   @return [Array<ActiveConnection>] all active connections
    dbus_property(:active_connections, "ActiveConnections") { |paths| paths.map { |path| ActiveConnection.new(bus, path) } }

    dbus_event(:state_changed, "StateChanged") { |state| [Enums.symbol(Enums::STATE, state)] }

    dbus_property_event(:connectivity_changed, "Connectivity") { |value| Enums.symbol(Enums::CONNECTIVITY, value) }

    dbus_event(:device_added, "DeviceAdded") do |path|
      [Device.for(bus, path)]
    rescue NotFound
      nil # already removed again
    end

    dbus_event(:device_removed, "DeviceRemoved") { |path| [Device.new(bus, path)] }

    # Connects to NetworkManager on the system bus.
    #
    # @param skip_version_check [Boolean] allow NetworkManager older than
    #   {MINIMUM_VERSION}; unsupported, for experimentation only
    # @param bus [Bus, nil] transport to use (for tests); a new one by default
    # @return [Client]
    # @raise [DaemonUnavailable] NetworkManager is not running or the bus is unreachable
    # @raise [UnsupportedVersion] NetworkManager is older than {MINIMUM_VERSION}
    def self.connect(skip_version_check: false, bus: nil)
      bus ||= Bus.new
      unless bus.name_has_owner?(Bus::SERVICE)
        bus.close
        raise DaemonUnavailable, "NetworkManager is not running (#{Bus::SERVICE} is not on the system bus)"
      end

      client = new(bus)
      client.send(:check_version!) unless skip_version_check
      client
    rescue UnsupportedVersion
      bus.close
      raise
    end

    # @param bus [Bus]
    def initialize(bus)
      super(bus, PATH)
    end

    # @return [Array<Device>] devices NetworkManager currently knows about
    def devices
      call_method("GetDevices").first.map { |path| Device.for(bus, path) }
    end

    # Finds a device by interface name.
    # @param name [String] e.g. "eth0", "wlan0"
    # @return [Device, nil]
    def device(name)
      path, = call_method("GetDeviceByIpIface", "s", name)
      Device.for(bus, path)
    rescue NotFound
      devices.find { |device| device.interface == name }
    end

    # @return [Settings] the saved connection profiles
    def settings
      Settings.new(bus)
    end

    # @return [Wifi] Wi-Fi networks
    def wifi
      Wifi.new(self)
    end

    # Activates a saved profile. By default this returns as soon as
    # NetworkManager accepts the request; the connection is then +:activating+
    # and may still fail. With +wait: true+ it returns when the connection is up
    # and its IP configuration can be read.
    #
    # If the profile is already active on the device, it is activated again.
    #
    #   active = nm.activate(nm.settings.find(id: "office"), device: nm.device("eth0"))
    #   active.state # => :activating
    #
    #   nm.activate(profile, wait: true).ip4_config.addresses # => ["10.0.0.5/24"]
    #
    # @param connection [Connection]
    # @param device [Device, nil] nil lets NetworkManager choose a suitable device
    # @param wait [Boolean] wait for the result
    # @param timeout [Numeric, nil] how long to wait, in seconds; nil waits forever
    # @return [ActiveConnection]
    # @raise [ActivationFailed] no device suits the profile, or the given one
    #   doesn't (reason +:no_suitable_device+); with +wait: true+ also when the
    #   activation fails later (see {ActiveConnection#wait_until_activated})
    # @raise [Timeout] only with +wait: true+. NetworkManager is still trying.
    # @raise [NotFound] the profile or the device doesn't exist any more
    # @raise [PermissionDenied]
    def activate(connection, device: nil, wait: false, timeout: 30)
      return request_activation(connection, device) unless wait

      ActivationWaiter.open(bus) do |waiter|
        waiter.wait(request_activation(connection, device), timeout: timeout)
      end
    end

    # Deactivates an active connection.
    # @param active [ActiveConnection]
    # @return [void]
    # @see ActiveConnection#deactivate
    def deactivate(active)
      active.deactivate
    end

    # Asks NetworkManager to re-check connectivity now and returns the result.
    # If connectivity checking is disabled, this returns the current state.
    # @return [Symbol, Integer] see {Enums::CONNECTIVITY}
    def check_connectivity
      Enums.symbol(Enums::CONNECTIVITY, call_method("CheckConnectivity").first)
    end

    # Enables or disables all networking. Disabling deactivates every
    # connection on the machine. Setting the current value is a no-op.
    # @param enabled [Boolean]
    # @raise [PermissionDenied] needs the polkit action +enable-disable-network+
    def networking_enabled=(enabled)
      enabled = boolean!(enabled)
      return if networking_enabled? == enabled

      call_method("Enable", "b", enabled)
    rescue InvalidState
      nil # changed concurrently to the requested value
    end

    # Turns the Wi-Fi radio on or off in software.
    # @param enabled [Boolean]
    # @raise [PermissionDenied] needs the polkit action +enable-disable-wifi+
    def wireless_enabled=(enabled)
      write_property("WirelessEnabled", "b", boolean!(enabled))
    end

    # What the calling process may do, according to polkit.
    #
    #   nm.permissions["org.freedesktop.NetworkManager.enable-disable-wifi"] # => :yes
    #
    # @return [Hash{String => Symbol}] polkit action => +:yes+, +:no+ or
    #   +:auth+ (allowed after authenticating)
    def permissions
      call_method("GetPermissions").first.transform_values { |result| Enums.symbol(Enums::PERMISSION, result) }
    end

    # Whether polkit allows an action without authentication.
    #
    #   nm.permitted?(:enable_disable_wifi)
    #   nm.permitted?("org.freedesktop.NetworkManager.network-control")
    #
    # @param action [Symbol, String] full action name, or the part after
    #   "org.freedesktop.NetworkManager." (underscores allowed for dashes)
    # @return [Boolean]
    def permitted?(action)
      name = action.to_s
      name = ACTION_PREFIX + name.tr("_", "-") unless name.start_with?(ACTION_PREFIX)
      permissions[name] == :yes
    end

    # Receives events on the calling thread until {#stop} is called, e.g. from
    # a callback, another thread or a signal trap:
    #
    #   trap("INT") { nm.stop }
    #   nm.run
    #
    # While the loop runs, properties are cached and kept current by events, so
    # reading them is cheap.
    #
    # @return [void]
    # @raise [InvalidState] the loop is already running
    # @raise [DaemonUnavailable] the system bus can't be reached, or was lost
    def run
      bus.event_loop.run
    end

    # Like {#run}, but on a background thread, which also runs the callbacks.
    # Everything that happens after this returns is received. The API can be
    # used from any thread meanwhile.
    #
    # If the system bus is lost, the loop ends and the {#on_error} handler
    # gets a {DaemonUnavailable}.
    #
    # @return [void]
    # @raise (see #run)
    def run_in_background
      bus.event_loop.run_in_background
    end

    # Ends {#run} or {#run_in_background}. Waits up to a second for a running
    # callback to return. Does nothing if the loop isn't running.
    # @return [Boolean] whether the loop has ended; false when called from a
    #   callback (the loop ends when it returns) or when one takes too long
    def stop
      bus.event_loop.stop
    end

    # @return [Boolean] whether the event loop is running
    def running?
      bus.event_loop.running?
    end

    # Sets what happens when a callback raises an exception. The loop keeps
    # running in any case. By default, the error is printed to stderr.
    #
    #   nm.on_error { |error| logger.error(error) }
    #
    # @yieldparam error [StandardError]
    # @return [void]
    def on_error(&handler)
      bus.event_loop.on_error(&handler)
    end

    # Stops the event loop and closes the D-Bus connection. The client and the
    # objects obtained from it can't be used afterwards.
    # @return [void]
    def close
      stop
      bus.close
    end

    private

    def request_activation(connection, device)
      path, = call_method("ActivateConnection", "ooo", connection.path, device&.path || "/", "/")
      ActiveConnection.new(bus, path)
    rescue NotFound => e
      # NetworkManager answers "unknown connection/device" for incompatible ones too.
      raise unless [connection, device].compact.all? { |object| exists?(object) }

      raise ActivationFailed.new(e.message, reason: :no_suitable_device, dbus_name: e.dbus_name)
    end

    def exists?(object)
      bus.get_all_properties(object.path, object.dbus_interface)
      true
    rescue NotFound
      false
    end

    def boolean!(value)
      return value if value == true || value == false

      raise ArgumentError, "expected true or false, got #{value.inspect}"
    end

    def check_version!
      running = version
      return if Gem::Version.correct?(running) && Gem::Version.new(running) >= MINIMUM_VERSION

      raise UnsupportedVersion,
        "NetworkManager #{running} is not supported (needs >= #{MINIMUM_VERSION}); " \
        "pass skip_version_check: true to try anyway"
    end
  end
end
