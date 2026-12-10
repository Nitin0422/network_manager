# frozen_string_literal: true

require "test_helper"

class SettingsCodecTest < Minitest::Test
  Codec = NetworkManager::SettingsCodec
  Schema = NetworkManager::SettingsSchema
  Types = NetworkManager::SettingsTypes
  Secret = NetworkManager::Secret
  RawValue = NetworkManager::RawValue

  SAMPLES = {
    string: "x",
    bool: true,
    int32: -5,
    uint32: 7,
    int64: -9,
    uint64: 9,
    strings: %w[a b],
    enum: :some_value,
    connection_type: :ethernet,
    secret: Secret.new("s3cret"),
    mac: "AA:BB:CC:DD:EE:FF",
    ssid: "net",
    ipv4_addresses: ["10.0.0.5/24"],
    ipv6_addresses: ["fd00::5/64"],
    ipv4_routes: [{dest: "10.1.0.0/16", next_hop: "10.0.0.1", metric: 10, table: 100}],
    ipv6_routes: [{dest: "fd01::/64"}],
    ipv4_dns: ["1.1.1.1"],
    ipv6_dns: ["2606:4700:4700::1111"]
  }.freeze

  def encode(settings) = Codec.encode(settings)

  def decode(data) = Codec.decode(data)

  def round_trip(settings) = decode(encode(settings))

  # Encodes like Bus does, marshals to bytes, and decodes the bytes in exact
  # mode: the same path as a real GetSettings reply.
  def through_the_wire(settings)
    type = DBus::Type::Parser.new("a{sa{sv}}").parse.first
    bytes = DBus::PacketMarshaller.new(endianness: :little).tap { |m| m.append(type, encode(settings)) }.packet
    data = DBus::PacketUnmarshaller.new(bytes, :little).unmarshall("a{sa{sv}}", mode: :exact).first
    decode(data)
  end

  def test_samples_cover_every_type
    assert_equal Types::TYPES.keys.sort, SAMPLES.keys.sort
  end

  def test_every_schema_property_encodes_with_its_signature_and_round_trips
    Schema::SETTINGS.each do |setting|
      setting.properties.each_value do |prop|
        sample = SAMPLES.fetch(prop.type)
        encoded = encode(setting.ruby_name => {prop.ruby_name => sample})
        variant = encoded.fetch(setting.dbus_name).fetch(prop.dbus_name)
        label = "#{setting.ruby_name}.#{prop.ruby_name}"

        assert_equal Types.fetch(prop.type).signature, variant.member_type.to_s, label
        assert_equal({setting.ruby_name => {prop.ruby_name => sample}}, through_the_wire(setting.ruby_name => {prop.ruby_name => sample}), label)
      end
    end
  end

  def test_ssid_is_sent_as_bytes
    variant = encode(wifi: {ssid: "café"})["802-11-wireless"]["ssid"]
    assert_equal "café".b.bytes, variant.value
    assert_equal "café", round_trip(wifi: {ssid: "café"})[:wifi][:ssid]
  end

  def test_non_utf8_ssid_stays_binary
    ssid = "\xFF\xFEnet".b
    decoded = round_trip(wifi: {ssid: ssid})[:wifi][:ssid]
    assert_equal Encoding::BINARY, decoded.encoding
    assert_equal ssid, decoded
  end

  def test_mac_accepts_common_formats_and_decodes_uppercase
    %w[aa:bb:cc:dd:ee:ff AA-BB-CC-DD-EE-FF aabbccddeeff].each do |mac|
      assert_equal [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF], encode(ethernet: {mac_address: mac})["802-3-ethernet"]["mac-address"].value
    end
    assert_equal "AA:BB:CC:DD:EE:FF", round_trip(ethernet: {mac_address: "aa:bb:cc:dd:ee:ff"})[:ethernet][:mac_address]
  end

  def test_ipv4_dns_uses_network_order_uint32
    assert_equal [16_843_009, 83_888_394], encode(ipv4: {dns: ["1.1.1.1", "10.9.0.5"]})["ipv4"]["dns"].value
  end

  def test_ipv6_dns_uses_byte_arrays_and_compressed_text
    value = encode(ipv6: {dns: ["2606:4700:4700::1111"]})["ipv6"]["dns"].value
    assert_equal [16, [0x26, 0x06]], [value.first.size, value.first.first(2)]
    assert_equal ["2606:4700:4700::1111"], round_trip(ipv6: {dns: ["2606:4700:4700::1111"]})[:ipv6][:dns]
  end

  def test_dns_with_server_name_uses_dns_data
    encoded = encode(ipv4: {dns: ["1.1.1.1#one.one.one.one"]})["ipv4"]
    refute encoded.key?("dns")
    assert_equal ["1.1.1.1#one.one.one.one"], encoded["dns-data"].value
    assert_equal ["1.1.1.1#one.one.one.one"], round_trip(ipv4: {dns: ["1.1.1.1#one.one.one.one"]})[:ipv4][:dns]
  end

  def test_addresses_become_address_data_with_uint32_prefix
    variant = encode(ipv4: {addresses: ["10.0.0.5/24"]})["ipv4"]["address-data"]
    assert_equal "aa{sv}", variant.member_type.to_s
    assert_equal [{"address" => "10.0.0.5", "prefix" => 24}], variant.value
    entry = variant.exact_value.exact_value.first.exact_value.to_h { |e| e.exact_value.then { |k, v| [k.value, v] } }
    assert_equal "u", entry["prefix"].member_type.to_s
  end

  def test_address_attributes_are_kept_as_raw_values
    settings = {ipv4: {addresses: [{address: "10.0.0.5/24", label: RawValue.new("s", "eth0:1")}]}}
    assert_equal settings, through_the_wire(settings)
  end

  def test_routes_become_route_data
    value = encode(ipv4: {routes: [{dest: "10.1.0.0/16", next_hop: "10.0.0.1", metric: 10}]})["ipv4"]["route-data"].value
    assert_equal [{"dest" => "10.1.0.0", "prefix" => 16, "next-hop" => "10.0.0.1", "metric" => 10}], value
  end

  def test_enums_map_dashes_and_underscores
    encoded = encode(wifi_security: {key_mgmt: :wpa_psk}, ipv4: {method: "link-local"})
    assert_equal "wpa-psk", encoded["802-11-wireless-security"]["key-mgmt"].value
    assert_equal "link-local", encoded["ipv4"]["method"].value
    assert_equal :link_local, round_trip(ipv4: {method: "link-local"})[:ipv4][:method]
  end

  def test_connection_type_aliases
    assert_equal "802-3-ethernet", encode(connection: {type: :ethernet})["connection"]["type"].value
    assert_equal "802-11-wireless", encode(connection: {type: :wifi})["connection"]["type"].value
    assert_equal "wifi-p2p", encode(connection: {type: :wifi_p2p})["connection"]["type"].value
    assert_equal "802-3-ethernet", encode(connection: {type: "802-3-ethernet"})["connection"]["type"].value
    assert_equal :wifi, round_trip(connection: {type: "802-11-wireless"})[:connection][:type]
    assert_equal :dummy, round_trip(connection: {type: :dummy})[:connection][:type]
  end

  def test_secret_accepts_plain_strings_and_decodes_to_secret
    assert_equal "pa55word", encode(wifi_security: {psk: "pa55word"})["802-11-wireless-security"]["psk"].value
    assert_equal Secret.new("pa55word"), round_trip(wifi_security: {psk: "pa55word"})[:wifi_security][:psk]
  end

  def test_decoded_settings_never_show_secrets
    decoded = round_trip(wifi_security: {psk: "pa55word"}, vpn: {"secret-password" => RawValue.new("s", "vpnpass")})
    refute_includes decoded.inspect, "pa55word"
    refute_includes decoded.inspect, "vpnpass"
  end

  def test_nil_values_are_omitted
    refute encode(connection: {id: "x", zone: nil})["connection"].key?("zone")
  end

  def test_unknown_setting_and_key_round_trip_as_raw_values
    settings = {proxy: {method: RawValue.new("i", 1), pac_url: RawValue.new("s", "http://x/pac")}}
    assert_equal({"proxy" => %w[method pac-url]}, encode(settings).transform_values(&:keys))
    assert_equal settings, through_the_wire(settings)
  end

  def test_string_names_are_used_verbatim
    encoded = encode("802-1x" => {"phase2-auth" => RawValue.new("s", "mschapv2")})
    assert_equal ["phase2-auth"], encoded["802-1x"].keys
  end

  def test_unknown_keys_keep_their_exact_type
    decoded = through_the_wire(ipv4: {method: :auto, dhcp_iaid: RawValue.new("s", "mac"), route_metric_x: RawValue.new("t", 5)})
    assert_equal "t", decoded[:ipv4][:route_metric_x].signature
  end

  def test_legacy_duplicates_are_dropped_on_decode
    raw = {
      "ipv4" => {
        "address-data" => Types.variant("aa{sv}", [{"address" => Types.variant("s", "10.0.0.5"), "prefix" => Types.variant("u", 24)}]),
        "addresses" => Types.variant("aau", [[83_888_394, 24, 0]]),
        "dns-data" => Types.variant("as", ["1.1.1.1"]),
        "dns" => Types.variant("au", [16_843_009]),
        "route-data" => Types.variant("aa{sv}", []),
        "routes" => Types.variant("aau", [])
      }
    }
    assert_equal({ipv4: {addresses: ["10.0.0.5/24"], dns: ["1.1.1.1"], routes: []}}, decode(raw))
  end

  def test_legacy_dns_is_used_when_dns_data_is_absent
    assert_equal({ipv4: {dns: ["1.1.1.1"]}}, decode("ipv4" => {"dns" => Types.variant("au", [16_843_009])}))
  end

  def test_rejects_wrongly_typed_values_with_property_path
    {
      {connection: {autoconnect: "yes"}} => /connection\.autoconnect: expected true or false/,
      {ethernet: {mtu: -1}} => /802-3-ethernet\.mtu: expected an integer/,
      {ethernet: {mac_address: "nope"}} => /mac-address: expected a MAC address/,
      {ipv4: {addresses: ["10.0.0.5"]}} => %r{ipv4\.address-data: expected "address/prefix"},
      {ipv4: {addresses: ["10.0.0.5/33"]}} => %r{expected "address/prefix"},
      {ipv4: {dns: ["fd00::1"]}} => /ipv4\.dns: expected an IPv4 address/,
      {ipv6: {dns: ["1.1.1.1"]}} => /ipv6\.dns: expected an IPv6 address/,
      {ipv4: {routes: ["10.0.0.0/8"]}} => /route-data: expected a Hash/,
      {connection: {permissions: "user:me"}} => /expected an Array/
    }.each do |settings, message|
      error = assert_raises(NetworkManager::InvalidSettings, settings.inspect) { encode(settings) }
      assert_match message, error.message
    end
  end

  def test_unknown_property_without_raw_value_is_rejected
    error = assert_raises(NetworkManager::InvalidSettings) { encode(ipv4: {frobnicate: 1}) }
    assert_match(/ipv4\.frobnicate: unknown property; pass NetworkManager::RawValue/, error.message)
  end

  def test_unknown_route_attribute_without_raw_value_is_rejected
    assert_raises(NetworkManager::InvalidSettings) { encode(ipv4: {routes: [{dest: "10.0.0.0/8", onlink: true}]}) }
  end

  def test_rejects_non_hash_input
    assert_raises(NetworkManager::InvalidSettings) { encode([]) }
    assert_raises(NetworkManager::InvalidSettings) { encode(connection: "x") }
  end

  def test_invalid_secret_is_not_shown_in_the_error
    error = assert_raises(NetworkManager::InvalidSettings) do
      NetworkManager::SettingsCodec.encode(wifi_security: {psk: 12345678})
    end
    assert_match(/802-11-wireless-security\.psk/, error.message)
    refute_includes error.message, "12345678"
  end
end
