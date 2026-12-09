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
end
