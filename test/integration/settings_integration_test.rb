# frozen_string_literal: true

require "integration_helper"

# T8: saved profiles read through client.settings match what nmcli reports.
class SettingsIntegrationTest < NetworkManager::IntegrationTest
  MISSING_UUID = "00000000-0000-0000-0000-000000000000"

  def setup
    super
    @nm = NetworkManager.connect
    @settings = @nm.settings
  end

  def teardown
    @nm&.close
    super
  end

  def test_connections_match_nmcli
    expected = nmcli("-t", "-f", "UUID", "connection").lines.map(&:strip).sort
    assert_equal expected, @settings.connections.map(&:uuid).sort
  end

  def test_hostname_matches_nmcli
    assert_equal nmcli("general", "hostname").strip, @settings.hostname.to_s
  end

  def test_find_by_uuid_and_id
    name = add_wifi_profile
    connection = @settings.find(id: name)

    assert_equal name, connection.id
    assert_equal connection, @settings.find(uuid: connection.uuid)
    assert_nil @settings.find(uuid: MISSING_UUID)
    assert_nil @settings.find(id: "#{PROFILE_PREFIX}missing")
  end

  def test_profile_shortcuts
    connection = @settings.find(id: add_wifi_profile)

    assert_equal :wifi, connection.type
    assert_equal false, connection.autoconnect?
    assert_equal true, connection.unsaved?
    assert_equal [:unsaved], connection.flags
    assert_equal nmcli("-g", "UUID,FILENAME", "connection").lines.map(&:chomp)
      .find { |line| line.start_with?(connection.uuid) }.split(":", 2).last, connection.filename
  end

  def test_secrets_are_returned_only_on_request
    connection = @settings.find(id: add_wifi_profile)

    refute connection.settings[:wifi_security].key?(:psk)
    assert_equal WIFI_PASSWORD, connection.secrets(:wifi_security)[:psk].reveal
    assert_equal({}, connection.secrets(:ipv4))
    assert_raises(NetworkManager::NotFound) { connection.secrets("802-1x") }
  end

  private

  # Adds an in-memory WPA2 profile with nmcli and returns its name.
  def add_wifi_profile
    name = "#{PROFILE_PREFIX}settings"
    nmcli("connection", "add", "save", "no", "type", "wifi", "con-name", name, "ifname", WIFI_CLIENT,
      "autoconnect", "no", "ssid", ACCESS_POINTS[:wpa2], "wifi-sec.key-mgmt", "wpa-psk", "wifi-sec.psk", WIFI_PASSWORD)
    name
  end
end
