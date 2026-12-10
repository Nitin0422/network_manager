# frozen_string_literal: true

module NetworkManager
  # A saved connection profile (NetworkManager's Settings.Connection object).
  # Obtained from {Settings#connections} and {Settings#find}.
  #
  # {#id}, {#uuid}, {#type} and {#autoconnect?} each read the whole profile
  # from D-Bus. To use several of them, call {#settings} once.
  class Connection < DBusObject
    # What NetworkManager answers when a setting has no stored secrets.
    NO_SECRETS = "org.freedesktop.NetworkManager.AgentManager.NoSecrets"
    private_constant :NO_SECRETS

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

    # The profile's settings, without secrets. NetworkManager leaves out
    # properties that have their default value.
    # @return [Hash{Symbol => Hash}] see {SettingsCodec} for the format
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
      spec = SettingsCodec.setting_spec(setting)
      name = spec ? spec.dbus_name : SettingsCodec.dbus_key(setting)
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
  end
end
