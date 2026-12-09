# frozen_string_literal: true

module NetworkManager
  # Entry point to NetworkManager: the root +/org/freedesktop/NetworkManager+
  # object. Create one with {NetworkManager.connect}.
  class Client < DBusObject
    # D-Bus object path of the NetworkManager root object.
    PATH = "/org/freedesktop/NetworkManager"

    # Oldest NetworkManager version this gem supports.
    MINIMUM_VERSION = Gem::Version.new("1.30")

    dbus_interface "org.freedesktop.NetworkManager"

    # @!method version
    #   @return [String] NetworkManager daemon version, e.g. "1.46.0"
    dbus_property :version, "Version"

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

    # Closes the D-Bus connection. The client and the objects obtained from it
    # can't be used afterwards.
    # @return [void]
    def close
      bus.close
    end

    private

    def check_version!
      running = version
      return if Gem::Version.correct?(running) && Gem::Version.new(running) >= MINIMUM_VERSION

      raise UnsupportedVersion,
        "NetworkManager #{running} is not supported (needs >= #{MINIMUM_VERSION}); " \
        "pass skip_version_check: true to try anyway"
    end
  end
end
