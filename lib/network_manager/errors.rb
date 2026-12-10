# frozen_string_literal: true

module NetworkManager
  # Base class for every error raised by this gem.
  class Error < StandardError
    # @return [String, nil] the D-Bus error name this error was translated from
    attr_reader :dbus_name

    # @param message [String, nil]
    # @param dbus_name [String, nil]
    def initialize(message = nil, dbus_name: nil)
      super(message)
      @dbus_name = dbus_name
    end
  end

  # NetworkManager is not running, or the system bus cannot be reached.
  class DaemonUnavailable < Error; end

  # The running NetworkManager is older than the gem supports.
  class UnsupportedVersion < Error; end

  # polkit refused the operation. See the README's "Permissions" section.
  class PermissionDenied < Error; end

  # The requested object (device, connection, property, method...) does not exist.
  class NotFound < Error; end

  # NetworkManager rejected the arguments of a call.
  class InvalidArguments < Error; end

  # NetworkManager rejected connection settings as invalid.
  class InvalidSettings < Error; end

  # The operation is not valid in the current state (e.g. already active, not active).
  class InvalidState < Error; end

  # The operation or connection type is not supported by this NetworkManager.
  class NotSupported < Error; end

  # A D-Bus call or a wait timed out.
  class Timeout < Error; end

  # A connection could not be activated.
  class ActivationFailed < Error
    # @return [Symbol, nil] why activation failed (e.g. +:no_secrets+), when known
    attr_reader :reason

    # @param message [String, nil]
    # @param reason [Symbol, nil]
    # @param dbus_name [String, nil]
    def initialize(message = nil, reason: nil, dbus_name: nil)
      super(message, dbus_name: dbus_name)
      @reason = reason
    end
  end

  # A D-Bus error with no more specific mapping. Check {#dbus_name}.
  class DBusError < Error; end

  # Translation of D-Bus error names into the gem's exception classes.
  module Errors
    # Prefix shared by NetworkManager D-Bus error names.
    NM = "org.freedesktop.NetworkManager"

    # Exact D-Bus error name => exception class.
    BY_NAME = {
      # NMManagerError
      "#{NM}.PermissionDenied" => PermissionDenied,
      "#{NM}.UnknownConnection" => NotFound,
      "#{NM}.UnknownDevice" => NotFound,
      "#{NM}.ConnectionNotAvailable" => ActivationFailed,
      "#{NM}.DependencyFailed" => ActivationFailed,
      "#{NM}.ConnectionNotActive" => InvalidState,
      "#{NM}.ConnectionAlreadyActive" => InvalidState,
      "#{NM}.AlreadyAsleepOrAwake" => InvalidState,
      "#{NM}.AlreadyEnabledOrDisabled" => InvalidState,
      "#{NM}.InvalidArguments" => InvalidArguments,
      "#{NM}.UnknownLogLevel" => InvalidArguments,
      "#{NM}.UnknownLogDomain" => InvalidArguments,
      "#{NM}.MissingPlugin" => NotSupported,
      # NMSettingsError
      "#{NM}.Settings.PermissionDenied" => PermissionDenied,
      "#{NM}.Settings.NotSupported" => NotSupported,
      "#{NM}.Settings.NotSupportedByPlugin" => NotSupported,
      "#{NM}.Settings.InvalidConnection" => InvalidSettings,
      "#{NM}.Settings.ReadOnlyConnection" => InvalidState,
      "#{NM}.Settings.UuidExists" => InvalidSettings,
      "#{NM}.Settings.InvalidHostname" => InvalidArguments,
      "#{NM}.Settings.InvalidArguments" => InvalidArguments,
      "#{NM}.Settings.VersionIdMismatch" => InvalidState,
      # NMConnectionError (setting validation)
      "#{NM}.Settings.Connection.InvalidProperty" => InvalidSettings,
      "#{NM}.Settings.Connection.MissingProperty" => InvalidSettings,
      "#{NM}.Settings.Connection.InvalidSetting" => InvalidSettings,
      "#{NM}.Settings.Connection.MissingSetting" => InvalidSettings,
      "#{NM}.Settings.Connection.PropertyNotFound" => InvalidSettings,
      "#{NM}.Settings.Connection.SettingNotFound" => NotFound,
      "#{NM}.Settings.Connection.PropertyNotSecret" => InvalidArguments,
      # NMDeviceError
      "#{NM}.Device.InvalidConnection" => InvalidSettings,
      "#{NM}.Device.IncompatibleConnection" => ActivationFailed,
      "#{NM}.Device.NotActive" => InvalidState,
      "#{NM}.Device.NotSoftware" => NotSupported,
      "#{NM}.Device.NotAllowed" => InvalidState,
      "#{NM}.Device.SpecificObjectNotFound" => NotFound,
      "#{NM}.Device.VersionIdMismatch" => InvalidState,
      "#{NM}.Device.MissingDependencies" => ActivationFailed,
      "#{NM}.Device.InvalidArgument" => InvalidArguments,
      # Generic D-Bus errors
      "org.freedesktop.DBus.Error.AccessDenied" => PermissionDenied,
      "org.freedesktop.DBus.Error.AuthFailed" => PermissionDenied,
      "org.freedesktop.DBus.Error.InteractiveAuthorizationRequired" => PermissionDenied,
      "org.freedesktop.DBus.Error.UnknownMethod" => NotFound,
      "org.freedesktop.DBus.Error.UnknownObject" => NotFound,
      "org.freedesktop.DBus.Error.UnknownInterface" => NotFound,
      "org.freedesktop.DBus.Error.UnknownProperty" => NotFound,
      "org.freedesktop.DBus.Error.InvalidArgs" => InvalidArguments,
      "org.freedesktop.DBus.Error.InvalidSignature" => InvalidArguments,
      "org.freedesktop.DBus.Error.PropertyReadOnly" => InvalidArguments,
      "org.freedesktop.DBus.Error.NotSupported" => NotSupported,
      "org.freedesktop.DBus.Error.ServiceUnknown" => DaemonUnavailable,
      "org.freedesktop.DBus.Error.NameHasNoOwner" => DaemonUnavailable,
      "org.freedesktop.DBus.Error.Disconnected" => DaemonUnavailable,
      "org.freedesktop.DBus.Error.NoReply" => Timeout,
      "org.freedesktop.DBus.Error.Timeout" => Timeout,
      "org.freedesktop.DBus.Error.TimedOut" => Timeout
    }.freeze

    # Fallbacks for NetworkManager error domains not listed above (agent
    # manager, VPN, future additions), matched on the last name component.
    BY_SUFFIX = {
      "PermissionDenied" => PermissionDenied,
      "NotSupported" => NotSupported,
      "InvalidArguments" => InvalidArguments,
      "InvalidArgument" => InvalidArguments
    }.freeze

    module_function

    # @param name [String] D-Bus error name
    # @return [Class] the exception class for +name+
    def class_for(name)
      BY_NAME.fetch(name) do
        name.to_s.start_with?(NM) && BY_SUFFIX[name.to_s.split(".").last] || DBusError
      end
    end

    # Builds the gem exception for a D-Bus error name and message.
    # @param name [String]
    # @param message [String, nil]
    # @return [NetworkManager::Error]
    def for_name(name, message = nil)
      klass = class_for(name)
      text = message || name
      text = "#{text} #{PERMISSION_HINT}" if klass == PermissionDenied
      klass.new(text, dbus_name: name)
    end

    # Appended to PermissionDenied messages.
    PERMISSION_HINT = "(polkit denied this; see the \"Permissions\" section of the network_manager README)"

    # Translates a ruby-dbus error into the gem's exception hierarchy.
    # @param error [DBus::Error]
    # @return [NetworkManager::Error]
    def translate(error)
      for_name(error.name, clean_message(error))
    end

    # The error text sent by the peer, without ruby-dbus's "; caused by" debug suffix.
    def clean_message(error)
      text = error.dbus_message&.params&.first
      text = error.message if text.nil? || text.to_s.empty?
      text.to_s.sub(/; caused by .*\z/m, "")
    end
  end
end
