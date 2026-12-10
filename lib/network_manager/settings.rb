# frozen_string_literal: true

module NetworkManager
  # The saved connection profiles (NetworkManager's Settings object).
  # Obtained from {Client#settings}.
  #
  #   nm.settings.connections.map(&:id)      # => ["Wired connection 1", "Home"]
  #   nm.settings.find(id: "Home")&.settings # => {connection: {...}, wifi: {...}, ...}
  class Settings < DBusObject
    # D-Bus object path of the Settings object.
    PATH = "/org/freedesktop/NetworkManager/Settings"

    # What NetworkManager answers when no profile has the requested UUID.
    UNKNOWN_UUID = "org.freedesktop.NetworkManager.Settings.InvalidConnection"
    private_constant :UNKNOWN_UUID

    dbus_interface "org.freedesktop.NetworkManager.Settings"

    # @!method hostname
    #   @return [String, nil] the machine's persistent hostname, nil when not set
    dbus_property(:hostname, "Hostname") { |name| name unless name.empty? }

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
