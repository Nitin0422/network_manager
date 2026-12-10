# frozen_string_literal: true

module NetworkManager
  # A saved connection profile (NetworkManager's Settings.Connection object).
  # Obtained from {Settings#connections} and {Settings#find}.
  #
  # {#id}, {#uuid}, {#type} and {#autoconnect?} each read the whole profile
  # from D-Bus. To use several of them, call {#settings} once.
  #
  # Events (see {DBusObject#on}):
  # - +:updated+ (no arguments): the profile's settings were changed
  class Connection < DBusObject
    # What NetworkManager answers when a setting has no stored secrets.
    NO_SECRETS = "org.freedesktop.NetworkManager.AgentManager.NoSecrets"
    private_constant :NO_SECRETS

    # Update2 flags: leave the profile on disk or in memory, as it is.
    KEEP_STORAGE = 0x0
    private_constant :KEEP_STORAGE

    dbus_interface "org.freedesktop.NetworkManager.Settings.Connection"

    # @!method unsaved?
    #   @return [Boolean] whether the profile has changes that are not saved to disk
    dbus_property :unsaved?, "Unsaved"

    # @!method filename
    #   @return [String, nil] the file that stores the profile. In-memory
    #     profiles have one under /run.
    dbus_property(:filename, "Filename") { |name| name unless name.empty? }

    # @!method flags
    #   @return [Array<Symbol, Integer>] e.g. +[:unsaved, :volatile]+
    #     (see {Enums::CONNECTION_FLAGS})
    dbus_property(:flags, "Flags") { |value| Enums.flags(Enums::CONNECTION_FLAGS, value) }

    dbus_event :updated, "Updated"

    # The profile's settings, without secrets. NetworkManager leaves out
    # properties that have their default value.
    # @return [Hash{Symbol => Hash}] see {file:docs/SETTINGS.md} for the format
    def settings
      SettingsCodec.decode(call_method("GetSettings", exact: true).first)
    end

    # The stored secrets of one setting.
    #
    #   connection.secrets(:wifi_security)[:psk].reveal # => "hunter22"
    #
    # @param setting [Symbol, String] e.g. +:wifi_security+, or the D-Bus name
    #   "802-11-wireless-security"
    # @return [Hash{Symbol => Secret, Object}] empty when no secrets are available
    # @raise [NotFound] the profile has no such setting
    # @raise [PermissionDenied] the caller may not read this profile's secrets
    def secrets(setting)
      name = SettingsCodec.setting_name(setting)
      data = SettingsCodec.variant_dict(call_method("GetSecrets", "s", name, exact: true).first)
      SettingsCodec.decode(data.slice(name)).values.first || {}
    rescue DBusError => e
      raise unless e.dbus_name == NO_SECRETS

      {}
    end

    # @return [String] the profile's name (connection.id)
    def id
      settings.dig(:connection, :id)
    end

    # @return [String] the profile's UUID (connection.uuid)
    def uuid
      settings.dig(:connection, :uuid)
    end

    # @return [Symbol, String] the profile's type (connection.type), e.g. +:ethernet+, +:wifi+
    def type
      settings.dig(:connection, :type)
    end

    # @return [Boolean] whether NetworkManager may activate the profile
    #   automatically (connection.autoconnect)
    def autoconnect?
      settings.fetch(:connection, {}).fetch(:autoconnect, true)
    end

    # Changes the profile. The given settings are merged into the current ones:
    # everything not mentioned is kept, including settings the gem doesn't know
    # and stored secrets. A value replaces the old one completely (Arrays are
    # not combined), and nil removes a property or a whole setting.
    #
    #   connection.update(ipv4: {method: :manual, addresses: ["10.0.0.5/24"]})
    #   connection.update(ipv4: {method: :auto, addresses: nil, gateway: nil})
    #
    # The profile stays where it is stored (on disk or in memory). If it is
    # active, most changes take effect the next time it is activated.
    #
    # NetworkManager keeps the stored secrets when it receives none, so
    # setting a profile's only secret to nil has no effect. Remove the whole
    # setting instead, e.g. +wifi_security: nil+.
    #
    # @param changes [Hash{Symbol => Hash, nil}] same format as {#settings}
    # @return [self]
    # @raise [InvalidSettings] the result is invalid; the message names the property
    # @raise [PermissionDenied]
    # @raise [NotFound] the profile has been deleted
    def update(changes)
      raise InvalidSettings, "changes must be a Hash, got #{changes.class}" unless changes.is_a?(Hash)

      current = settings
      # When NetworkManager receives any secret it forgets all the others.
      current = ProfileBuilder.merge(current, stored_secrets(current)) if ProfileBuilder.secrets?(changes)
      merged = ProfileBuilder.merge(current, changes)
      call_method("Update2", "a{sa{sv}}ua{sv}", SettingsCodec.encode(merged), KEEP_STORAGE, {})
      self
    end

    # Deletes the profile. If it is active, its connection is deactivated.
    # @return [void]
    # @raise [PermissionDenied]
    # @raise [NotFound] the profile has already been deleted
    def delete
      call_method("Delete")
      nil
    end

    private

    # Secrets of every setting that can have them.
    def stored_secrets(current)
      names = current.keys.select do |name|
        spec = SettingsCodec.setting_spec(name)
        spec.nil? || spec.properties.each_value.any? { |property| property.type == :secret }
      end
      names.to_h { |name| [name, secrets(name)] }
    end
  end
end
