# frozen_string_literal: true

require "test_helper"

class ErrorsTest < Minitest::Test
  NM = "org.freedesktop.NetworkManager"

  EXPECTED = {
    "#{NM}.PermissionDenied" => NetworkManager::PermissionDenied,
    "#{NM}.Settings.PermissionDenied" => NetworkManager::PermissionDenied,
    "org.freedesktop.DBus.Error.AccessDenied" => NetworkManager::PermissionDenied,
    "#{NM}.UnknownConnection" => NetworkManager::NotFound,
    "#{NM}.UnknownDevice" => NetworkManager::NotFound,
    "#{NM}.Device.SpecificObjectNotFound" => NetworkManager::NotFound,
    "org.freedesktop.DBus.Error.UnknownMethod" => NetworkManager::NotFound,
    "org.freedesktop.DBus.Error.UnknownObject" => NetworkManager::NotFound,
    "#{NM}.ConnectionNotAvailable" => NetworkManager::ActivationFailed,
    "#{NM}.Device.IncompatibleConnection" => NetworkManager::ActivationFailed,
    "#{NM}.ConnectionAlreadyActive" => NetworkManager::InvalidState,
    "#{NM}.Device.NotActive" => NetworkManager::InvalidState,
    "#{NM}.Settings.InvalidConnection" => NetworkManager::InvalidSettings,
    "#{NM}.Settings.Connection.InvalidProperty" => NetworkManager::InvalidSettings,
    "#{NM}.Settings.Connection.MissingSetting" => NetworkManager::InvalidSettings,
    "#{NM}.InvalidArguments" => NetworkManager::InvalidArguments,
    "org.freedesktop.DBus.Error.InvalidArgs" => NetworkManager::InvalidArguments,
    "#{NM}.Settings.NotSupported" => NetworkManager::NotSupported,
    "org.freedesktop.DBus.Error.ServiceUnknown" => NetworkManager::DaemonUnavailable,
    "org.freedesktop.DBus.Error.NoReply" => NetworkManager::Timeout,
    # Suffix fallbacks for domains without explicit entries
    "#{NM}.AgentManager.PermissionDenied" => NetworkManager::PermissionDenied,
    "#{NM}.VPN.Error.InvalidArguments" => NetworkManager::InvalidArguments,
    # Unknown names
    "#{NM}.SomethingNew" => NetworkManager::DBusError,
    "com.example.Error.Weird" => NetworkManager::DBusError
  }.freeze

  def test_maps_dbus_error_names_to_exception_classes
    EXPECTED.each do |name, klass|
      assert_equal klass, NetworkManager::Errors.class_for(name), "for #{name}"
    end
  end

  def test_suffix_fallback_only_applies_to_networkmanager_names
    assert_equal NetworkManager::DBusError, NetworkManager::Errors.class_for("com.example.PermissionDenied")
  end

  def test_all_errors_descend_from_base_error
    EXPECTED.each_value { |klass| assert_operator klass, :<, NetworkManager::Error }
    assert_operator NetworkManager::Error, :<, StandardError
  end

  def test_for_name_keeps_message_and_dbus_name
    error = NetworkManager::Errors.for_name("#{NM}.UnknownDevice", "No device found")
    assert_instance_of NetworkManager::NotFound, error
    assert_equal "No device found", error.message
    assert_equal "#{NM}.UnknownDevice", error.dbus_name
  end

  def test_translate_strips_ruby_dbus_debug_suffix
    raw = DBus::Error.new("Connection could not be found.; caused by 3 sender=:1.14 -> dest=:1.9 serial=1",
      "#{NM}.UnknownConnection")
    error = NetworkManager::Errors.translate(raw)
    assert_instance_of NetworkManager::NotFound, error
    assert_equal "Connection could not be found.", error.message
  end

  def test_translate_prefers_text_from_the_dbus_message
    outgoing = DBus::Message.new(DBus::Message::ERROR)
    outgoing.error_name = "#{NM}.PermissionDenied"
    outgoing.reply_serial = 1
    outgoing.add_param("s", "Not authorized to control networking.")
    received, = DBus::Message.new.unmarshall_buffer(outgoing.marshall) # params as a received reply has them
    error = NetworkManager::Errors.translate(DBus::Error.new(received))
    assert_instance_of NetworkManager::PermissionDenied, error
    assert_equal "Not authorized to control networking. #{NetworkManager::Errors::PERMISSION_HINT}", error.message
  end

  def test_only_permission_denied_gets_the_polkit_hint
    assert_includes NetworkManager::Errors.for_name("#{NM}.Settings.PermissionDenied", "no").message, "Permissions"
    refute_includes NetworkManager::Errors.for_name("#{NM}.UnknownDevice", "no").message, "Permissions"
  end

  def test_activation_failed_carries_reason
    error = NetworkManager::ActivationFailed.new("failed", reason: :no_secrets)
    assert_equal :no_secrets, error.reason
    assert_nil NetworkManager::Errors.for_name("#{NM}.DependencyFailed").reason
  end
end
