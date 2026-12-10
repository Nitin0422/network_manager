# frozen_string_literal: true

require "integration_helper"

# T9: profiles created, changed and deleted through the gem, against the real daemon.
class ProfileCrudIntegrationTest < NetworkManager::IntegrationTest
  ETH = "#{PROFILE_PREFIX}eth"
  WIFI = "#{PROFILE_PREFIX}wifi"
  NO_AUTOCONNECT = {autoconnect: false}.freeze

  def setup
    super
    @nm = NetworkManager.connect
    @settings = @nm.settings
  end

  def teardown
    @nm&.close
    super
  end

  def add_ethernet(**opts)
    @settings.add(type: :ethernet, id: ETH, interface_name: DUMMY, connection: NO_AUTOCONNECT, persist: false, **opts)
  end

  def add_wifi(**opts)
    @settings.add(type: :wifi, id: WIFI, interface_name: WIFI_CLIENT, ssid: ACCESS_POINTS[:wpa2],
      connection: NO_AUTOCONNECT, persist: false, **opts)
  end

  def test_ethernet_lifecycle
    connection = add_ethernet(ethernet: {mtu: 1400})
    assert_equal [ETH, :ethernet, true], [connection.id, connection.type, connection.unsaved?]
    assert_equal :auto, connection.settings[:ipv4][:method]
    uuid = connection.uuid

    connection.update(ipv4: {method: :manual, addresses: ["10.77.0.5/24"], gateway: "10.77.0.1"})
    updated = connection.settings
    assert_equal [:manual, ["10.77.0.5/24"], "10.77.0.1"], updated[:ipv4].values_at(:method, :addresses, :gateway)
    assert_equal [uuid, 1400], [updated[:connection][:uuid], updated[:ethernet][:mtu]], "other settings are kept"
    assert_equal "10.77.0.5/24", nmcli("-g", "ipv4.addresses", "connection", "show", uuid).strip

    connection.update(ipv4: {method: :auto, addresses: nil, gateway: nil})
    assert_equal :auto, connection.settings[:ipv4][:method]
    assert_empty connection.settings[:ipv4][:addresses]

    connection.delete
    assert_nil @settings.find(uuid: uuid)
    assert_raises(NetworkManager::NotFound) { connection.delete }
    assert_empty test_profiles
  end

  def test_wifi_lifecycle_keeps_the_password
    connection = add_wifi(password: WIFI_PASSWORD)
    assert_equal ACCESS_POINTS[:wpa2], connection.settings[:wifi][:ssid]

    connection.update(ipv4: {method: :manual, addresses: ["10.77.0.6/24"]})
    assert_equal :manual, connection.settings[:ipv4][:method]
    assert_equal WIFI_PASSWORD, connection.secrets(:wifi_security)[:psk].reveal

    connection.update(wifi_security: {psk: "another-pass"})
    assert_equal "another-pass", connection.secrets(:wifi_security)[:psk].reveal

    connection.update(wifi_security: nil)
    refute connection.settings.key?(:wifi_security)

    connection.delete
    assert_empty test_profiles
  end

  def test_changing_one_secret_keeps_the_others
    connection = add_wifi(wifi_security: {key_mgmt: :none, wep_key0: "aaaaa", wep_key1: "bbbbb"})
    connection.update(wifi_security: {wep_key0: "ccccc"})

    assert_equal({wep_key0: "ccccc", wep_key1: "bbbbb"}, connection.secrets(:wifi_security).transform_values(&:reveal))
  end

  def test_persisted_profile_is_saved_and_stays_saved
    connection = @settings.add(type: :ethernet, id: ETH, interface_name: DUMMY, connection: NO_AUTOCONNECT)
    assert_equal false, connection.unsaved?
    connection.update(ipv4: {method: :disabled})
    assert_equal false, connection.unsaved?
    assert_equal :disabled, connection.settings[:ipv4][:method]
  end

  def test_update_keeps_an_in_memory_profile_in_memory
    connection = add_ethernet
    connection.update(ethernet: {mtu: 1400})
    assert_equal true, connection.unsaved?
  end

  def test_invalid_settings_name_the_property
    error = assert_raises(NetworkManager::InvalidSettings) { add_ethernet(ipv4: {method: :manual}) }
    assert_match(/\Aipv4\.method: /, error.message)

    connection = add_ethernet
    error = assert_raises(NetworkManager::InvalidSettings) { connection.update(ipv4: {gateway: "10.77.0.1"}) }
    assert_match(/\Aipv4\.gateway: /, error.message)
    assert_nil connection.settings[:ipv4][:gateway], "a rejected update changes nothing"
  end
end
