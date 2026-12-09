# frozen_string_literal: true

require "integration_helper"

# T5: settings encoded by the codec are accepted by NetworkManager, read back
# identically, and survive decode -> encode without losing keys or types.
class SettingsCodecIntegrationTest < NetworkManager::IntegrationTest
  SETTINGS_PATH = "/org/freedesktop/NetworkManager/Settings"
  SETTINGS_IFACE = "org.freedesktop.NetworkManager.Settings"
  CONNECTION_IFACE = "org.freedesktop.NetworkManager.Settings.Connection"
  IN_MEMORY_NO_AUTOCONNECT = 0x2 | 0x20

  # Deprecated duplicates NetworkManager adds; the codec drops them on purpose.
  LEGACY_KEYS = %w[ipv4.addresses ipv4.routes ipv4.dns-data ipv6.addresses ipv6.routes ipv6.dns-data].freeze

  ETHERNET = {
    connection: {id: "#{PROFILE_PREFIX}codec-eth", type: :ethernet, interface_name: VETH, autoconnect: false},
    ethernet: {mtu: 1400, mac_address_blacklist: ["02:00:00:00:00:01"]},
    ipv4: {
      method: :manual,
      addresses: ["10.77.0.5/24", "10.77.0.6/24"],
      gateway: "10.77.0.1",
      dns: ["1.1.1.1", "9.9.9.9"],
      dns_search: ["example.test"],
      routes: [{dest: "10.78.0.0/16", next_hop: "10.77.0.1", metric: 50}],
      route_metric: 300,
      may_fail: false # non-default; GetSettings omits default values
    },
    ipv6: {method: :manual, addresses: ["fd77::5/64"], dns: ["2606:4700:4700::1111"]}
  }.freeze

  WIFI = {
    connection: {id: "#{PROFILE_PREFIX}codec-wifi", type: :wifi, interface_name: WIFI_CLIENT, autoconnect: false},
    wifi: {ssid: ACCESS_POINTS[:wpa2], mode: :infrastructure},
    wifi_security: {key_mgmt: :wpa_psk, psk: WIFI_PASSWORD},
    ipv4: {method: :auto},
    ipv6: {method: :ignore}
  }.freeze

  def setup
    super
    @client = NetworkManager.connect
    @bus = @client.bus
  end

  def teardown
    @client&.close
    super
  end

  def test_ethernet_profile_round_trips
    assert_round_trip(ETHERNET)
  end

  def test_wifi_profile_round_trips_and_keeps_secret_out_of_settings
    path = add(WIFI)
    decoded = settings_of(path)

    assert_nil decoded[:wifi_security][:psk], "GetSettings must not return secrets"
    assert_equal NetworkManager::Secret.new(WIFI_PASSWORD), secrets_of(path, "802-11-wireless-security")[:wifi_security][:psk]
    assert_round_trip(WIFI, path: path, ignore: [%i[wifi_security psk]])
  end

  def test_decode_then_encode_keeps_every_key_with_its_type
    path = add(ETHERNET)
    data = raw_settings(path)
    original = flatten(data)
    again = flatten(NetworkManager::SettingsCodec.encode(NetworkManager::SettingsCodec.decode(data)))

    assert_equal [], again.keys - original.keys, "re-encoding must not invent keys"
    assert_equal [], (original.keys - again.keys - LEGACY_KEYS), "only legacy duplicates may be dropped"
    (original.keys & again.keys).each do |key|
      assert_equal original[key], again[key], "#{key} changed type or value"
    end
  end

  def test_modified_settings_are_accepted_by_update
    path = add(ETHERNET)
    decoded = settings_of(path)
    decoded[:ipv4][:dns] = ["8.8.8.8"]
    @bus.call(path, CONNECTION_IFACE, "Update2", "a{sa{sv}}ua{sv}",
      NetworkManager::SettingsCodec.encode(decoded), 0x2, {})

    updated = settings_of(path)
    assert_equal ["8.8.8.8"], updated[:ipv4][:dns]
    assert_equal ETHERNET[:ipv4][:addresses], updated[:ipv4][:addresses], "untouched keys survive the update"
    assert_equal ETHERNET[:ethernet][:mtu], updated[:ethernet][:mtu]
  end

  def test_invalid_settings_are_reported_with_property_path
    bad = ETHERNET.merge(connection: ETHERNET[:connection].merge(id: "#{PROFILE_PREFIX}codec-bad"),
      ipv4: {method: :manual}) # manual without addresses is invalid
    error = assert_raises(NetworkManager::InvalidSettings) { add(bad) }
    assert_match(/ipv4/, error.message)
  end

  private

  # Values are compared key by key. Test data avoids default values (e.g.
  # hidden: false) because GetSettings omits them, and contradictory ones (a
  # gateway with never_default: true) because NetworkManager normalises them away.
  def assert_round_trip(settings, path: add(settings), ignore: [])
    decoded = settings_of(path)
    settings.each do |setting, props|
      props.each do |key, value|
        next if ignore.include?([setting, key])

        assert_equal value, decoded.dig(setting, key), "#{setting}.#{key}"
      end
    end
  end

  def add(settings)
    path, = @bus.call(SETTINGS_PATH, SETTINGS_IFACE, "AddConnection2", "a{sa{sv}}ua{sv}",
      NetworkManager::SettingsCodec.encode(settings), IN_MEMORY_NO_AUTOCONNECT, {})
    path
  end

  def raw_settings(path)
    @bus.call(path, CONNECTION_IFACE, "GetSettings", exact: true).first
  end

  def settings_of(path)
    NetworkManager::SettingsCodec.decode(raw_settings(path))
  end

  def secrets_of(path, setting)
    NetworkManager::SettingsCodec.decode(@bus.call(path, CONNECTION_IFACE, "GetSecrets", "s", setting, exact: true).first)
  end

  # {"ipv4.dns" => ["au", [...]]}
  def flatten(data)
    codec = NetworkManager::SettingsCodec
    codec.variant_dict(data).flat_map do |setting, props|
      codec.variant_dict(props).map { |key, variant| ["#{setting}.#{key}", [variant.member_type.to_s, variant.value]] }
    end.to_h
  end
end
