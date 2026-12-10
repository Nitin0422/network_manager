# frozen_string_literal: true

module NetworkManager
  # A saved connection profile (NetworkManager's Settings.Connection object).
  # Task 8 extends this class; for now it reads the profile's settings.
  class Connection < DBusObject
    dbus_interface "org.freedesktop.NetworkManager.Settings.Connection"

    # The profile's settings, without secrets.
    # @return [Hash{Symbol => Hash}] see {SettingsCodec} for the format
    def settings
      SettingsCodec.decode(call_method("GetSettings", exact: true).first)
    end

    # @return [String] the profile's name (connection.id)
    def id
      settings.dig(:connection, :id)
    end

    # @return [String] the profile's UUID (connection.uuid)
    def uuid
      settings.dig(:connection, :uuid)
    end
  end
end
