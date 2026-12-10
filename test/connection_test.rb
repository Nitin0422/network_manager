# frozen_string_literal: true

require "test_helper"

class ConnectionTest < Minitest::Test
  PATH = "/org/freedesktop/NetworkManager/Settings/4"
  IFACE = "org.freedesktop.NetworkManager.Settings.Connection"
  NM = "org.freedesktop.NetworkManager"

  def setup
    @bus = FakeBus.new
    @connection = NetworkManager::Connection.new(@bus, PATH)
    stub_settings
  end

  def stub_settings(connection = {})
    encoded = encode(connection: {id: "office", uuid: "u-4", type: :ethernet}.merge(connection))
    @bus.on_method(PATH, IFACE, "GetSettings") { [encoded] }
  end

  def encode(settings)
    NetworkManager::SettingsCodec.encode(settings)
  end

  def with_properties(properties)
    @bus.add_object(PATH, IFACE, properties)
    @connection
  end

  def test_settings_are_decoded
    assert_equal({connection: {id: "office", uuid: "u-4", type: :ethernet}}, @connection.settings)
  end

  def test_id_uuid_and_type
    assert_equal "office", @connection.id
    assert_equal "u-4", @connection.uuid
    assert_equal :ethernet, @connection.type
  end

  def test_autoconnect_defaults_to_true_when_omitted
    assert_equal true, @connection.autoconnect?
  end

  def test_autoconnect_disabled
    stub_settings(autoconnect: false)
    assert_equal false, @connection.autoconnect?
  end

  def test_unsaved
    assert_equal true, with_properties("Unsaved" => true).unsaved?
    assert_equal false, with_properties("Unsaved" => false).unsaved?
  end

  def test_filename_is_nil_when_empty
    assert_equal "/etc/x.nmconnection", with_properties("Filename" => "/etc/x.nmconnection").filename
    assert_nil with_properties("Filename" => "").filename
  end

  def test_flags
    assert_equal [], with_properties("Flags" => 0).flags
    assert_equal %i[unsaved nm_generated external], with_properties("Flags" => 0xb).flags
  end

  def test_reading_the_profile_never_requests_secrets
    with_properties("Unsaved" => false, "Filename" => "", "Flags" => 0)
    %i[settings id uuid type autoconnect? unsaved? filename flags inspect].each { |reader| @connection.public_send(reader) }
    refute(@bus.calls.any? { |call| call.include?("GetSecrets") })
  end

  def test_secrets_returns_only_the_requested_setting
    requested = nil
    @bus.on_method(PATH, IFACE, "GetSecrets") do |name|
      requested = name
      [encode(connection: {}, wifi: {}, wifi_security: {psk: "hunter22"})]
    end

    secrets = @connection.secrets(:wifi_security)
    assert_equal "802-11-wireless-security", requested
    assert_equal({psk: NetworkManager::Secret.new("hunter22")}, secrets)
    refute_includes secrets.inspect, "hunter22"
    assert_equal secrets, @connection.secrets("802-11-wireless-security")
  end

  def test_secrets_of_a_setting_outside_the_schema
    requested = nil
    @bus.on_method(PATH, IFACE, "GetSecrets") do |name|
      requested = name
      [{}]
    end
    assert_equal({}, @connection.secrets(:some_setting))
    assert_equal "some-setting", requested
  end

  def test_secrets_is_empty_when_none_are_available
    @bus.fail_method(PATH, IFACE, "GetSecrets", "#{NM}.AgentManager.NoSecrets")
    assert_equal({}, @connection.secrets(:wifi_security))
  end

  def test_secrets_raises_permission_denied
    @bus.fail_method(PATH, IFACE, "GetSecrets", "#{NM}.Settings.PermissionDenied")
    assert_raises(NetworkManager::PermissionDenied) { @connection.secrets(:wifi_security) }
  end

  def test_secrets_raises_not_found_for_a_missing_setting
    @bus.fail_method(PATH, IFACE, "GetSecrets", "#{NM}.Settings.Connection.SettingNotFound")
    assert_raises(NetworkManager::NotFound) { @connection.secrets(:wifi_security) }
  end

  def test_secrets_does_not_hide_other_dbus_errors
    @bus.fail_method(PATH, IFACE, "GetSecrets", "#{NM}.AgentManager.Failed")
    assert_raises(NetworkManager::DBusError) { @connection.secrets(:wifi_security) }
  end
end
