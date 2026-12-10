# frozen_string_literal: true

module NetworkManager
  # The saved connection profiles (NetworkManager's Settings object).
  # Obtained from {Client#settings}.
  #
  #   nm.settings.connections.map(&:id)      # => ["Wired connection 1", "Home"]
  #   nm.settings.find(id: "Home")&.settings # => {connection: {...}, wifi: {...}, ...}
  #
  # Events (see {DBusObject#on}):
  # - +:connection_added+ passes the new {Connection}
  # - +:connection_removed+ passes the deleted {Connection}. It equals the
  #   {Connection} obtained earlier, but don't read it: that normally raises
  #   {NotFound}.
  class Settings < DBusObject
    # D-Bus object path of the Settings object.
    PATH = "/org/freedesktop/NetworkManager/Settings"

    # What NetworkManager answers when no profile has the requested UUID.
    UNKNOWN_UUID = "org.freedesktop.NetworkManager.Settings.InvalidConnection"
    private_constant :UNKNOWN_UUID

    # AddConnection2 flags.
    TO_DISK = 0x1
    IN_MEMORY = 0x2
    private_constant :TO_DISK, :IN_MEMORY

    dbus_interface "org.freedesktop.NetworkManager.Settings"

    # @!method hostname
    #   @return [String, nil] the machine's persistent hostname, nil when not set
    dbus_property(:hostname, "Hostname") { |name| name unless name.empty? }

    dbus_event(:connection_added, "NewConnection") { |path| [Connection.new(bus, path)] }

    dbus_event(:connection_removed, "ConnectionRemoved") { |path| [Connection.new(bus, path)] }

    # @param bus [Bus]
    def initialize(bus)
      super(bus, PATH)
    end

    # @return [Array<Connection>] saved profiles visible to the calling user,
    #   including in-memory ones
    def connections
      call_method("ListConnections").first.map { |path| Connection.new(bus, path) }
    end

    # Finds a profile by UUID or by name. Give exactly one of them.
    #
    # Names are not unique; the first match is returned. To get all of them,
    # filter {#connections}.
    #
    # @param uuid [String, nil]
    # @param id [String, nil] the profile's name, e.g. "Home"
    # @return [Connection, nil]
    # @raise [ArgumentError] unless exactly one of +uuid+ and +id+ is given
    def find(uuid: nil, id: nil)
      raise ArgumentError, "give exactly one of uuid: and id:" unless uuid.nil? ^ id.nil?

      uuid ? find_by_uuid(uuid) : find_by_id(id)
    end

    # Creates a profile.
    #
    #   nm.settings.add(type: :ethernet, id: "office", interface_name: "eth0",
    #     ipv4: {addresses: ["10.0.0.5/24"], gateway: "10.0.0.1", dns: ["1.1.1.1"]})
    #   nm.settings.add(type: :wifi, id: "Home", ssid: "Home", password: "hunter22")
    #
    # Defaults: a random UUID, any interface, and automatic IPv4 and IPv6, or
    # +method: :manual+ when +addresses+ are given without a method.
    #
    # NetworkManager may activate the new profile right away. To prevent that,
    # pass <tt>connection: {autoconnect: false}</tt>.
    #
    # @param type [Symbol] +:ethernet+ or +:wifi+
    # @param id [String] the profile's name
    # @param persist [Boolean] false keeps the profile in memory only, until
    #   NetworkManager stops or the machine restarts
    # @param opts [Hash] settings in the format of {Connection#settings}, e.g.
    #   +ipv4:+, +wifi:+, +connection:+, and the shortcuts below
    # @option opts [String] :interface_name only use the profile on this interface
    # @option opts [String] :ssid Wi-Fi network name
    # @option opts [String, Secret] :password WPA password. Implies +key_mgmt:
    #   :wpa_psk+; for WPA3 add <tt>wifi_security: {key_mgmt: :sae}</tt>
    # @return [Connection]
    # @raise [ArgumentError] unsupported type, or Wi-Fi shortcuts on another type
    # @raise [InvalidSettings] the message names the invalid property
    # @raise [PermissionDenied]
    def add(type:, id:, persist: true, **opts)
      profile = SettingsCodec.encode(ProfileBuilder.build(type: type, id: id, **opts))
      path, = call_method("AddConnection2", "a{sa{sv}}ua{sv}", profile, persist ? TO_DISK : IN_MEMORY, {})
      Connection.new(bus, path)
    end

    private

    def find_by_uuid(uuid)
      path, = call_method("GetConnectionByUuid", "s", uuid)
      Connection.new(bus, path)
    rescue InvalidSettings => e
      raise unless e.dbus_name == UNKNOWN_UUID
    end

    def find_by_id(id)
      connections.find do |connection|
        connection.id == id
      rescue NotFound
        false # deleted since it was listed
      end
    end
  end
end
