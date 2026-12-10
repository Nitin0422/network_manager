# frozen_string_literal: true

require "test_helper"

class ProfileBuilderTest < Minitest::Test
  Builder = NetworkManager::ProfileBuilder

  def build(type: :ethernet, id: "lab", **opts)
    Builder.build(type: type, id: id, **opts)
  end

  def test_ethernet_defaults
    profile = build
    assert_match(/\A\h{8}-\h{4}-4\h{3}-\h{4}-\h{12}\z/, profile[:connection].delete(:uuid))
    assert_equal({connection: {id: "lab", type: :ethernet}, ipv4: {method: :auto}, ipv6: {method: :auto}}, profile)
  end

  def test_each_profile_gets_its_own_uuid
    refute_equal build[:connection][:uuid], build[:connection][:uuid]
  end

  def test_given_settings_override_defaults
    profile = build(connection: {uuid: "u", autoconnect: false}, ipv4: {method: :disabled}, ipv6: nil)
    assert_equal({uuid: "u", autoconnect: false, id: "lab", type: :ethernet}, profile[:connection])
    assert_equal({method: :disabled}, profile[:ipv4])
    refute profile.key?(:ipv6)
  end

  def test_addresses_imply_manual_unless_a_method_is_given
    assert_equal :manual, build(ipv4: {addresses: ["10.0.0.5/24"]})[:ipv4][:method]
    assert_equal :manual, build("ipv6" => {addresses: ["fd00::5/64"]})[:ipv6][:method]
    assert_equal :auto, build(ipv4: {addresses: ["10.0.0.5/24"], method: :auto})[:ipv4][:method]
    assert_equal :auto, build(ipv4: {addresses: []})[:ipv4][:method]
  end

  def test_interface_name
    assert_equal "eth0", build(interface_name: "eth0")[:connection][:interface_name]
  end

  def test_wifi_shortcuts
    profile = build(type: :wifi, ssid: "Home", password: "hunter22", wifi: {hidden: true})
    assert_equal({ssid: "Home", hidden: true}, profile[:wifi])
    assert_equal({key_mgmt: :wpa_psk, psk: "hunter22"}, profile[:wifi_security])
  end

  def test_open_wifi_has_no_security
    refute build(type: :wifi, ssid: "Cafe").key?(:wifi_security)
  end

  def test_key_management_can_be_overridden
    profile = build(type: :wifi, ssid: "Home", password: "hunter22", wifi_security: {key_mgmt: :sae})
    assert_equal({psk: "hunter22", key_mgmt: :sae}, profile[:wifi_security])
  end

  def test_rejects_unsupported_types_and_misplaced_shortcuts
    assert_raises(ArgumentError) { build(type: :vpn) }
    assert_raises(ArgumentError) { build(ssid: "Home") }
    error = assert_raises(ArgumentError) { build(password: "hunter22") }
    refute_includes error.message, "hunter22"
  end

  def test_misspelled_option_is_rejected
    error = assert_raises(NetworkManager::InvalidSettings) { build(interfce_name: "eth0") }
    assert_match(/interfce-name/, error.message)
  end

  def test_merge_keeps_replaces_and_removes
    base = {ipv4: {method: :manual, gateway: "10.0.0.1", dns: ["1.1.1.1"]}, ethernet: {mtu: 1400}}
    merged = Builder.merge(base, ipv4: {gateway: nil, dns: ["8.8.8.8"]}, ethernet: nil, wifi: {ssid: "x"})

    assert_equal({ipv4: {method: :manual, dns: ["8.8.8.8"]}, wifi: {ssid: "x"}}, merged)
    assert_equal "10.0.0.1", base[:ipv4][:gateway], "the original is not modified"
  end

  def test_merge_matches_ruby_and_dbus_names
    raw = NetworkManager::RawValue.new("u", 1300)
    base = {ethernet: {mtu: 1400}, connection: {interface_name: "eth0", id: "a"}}
    merged = Builder.merge(base, "802-3-ethernet" => {"mtu" => raw}, :connection => {"interface-name" => nil})
    assert_equal({ethernet: {"mtu" => raw}, connection: {id: "a"}}, merged)
  end

  def test_secrets_are_detected
    assert Builder.secrets?(wifi_security: {psk: "x"})
    assert Builder.secrets?(wifi_security: {psk: nil})
    assert Builder.secrets?("802-1x" => {password: NetworkManager::RawValue.new("s", "x")})
    refute Builder.secrets?(wifi_security: {key_mgmt: :sae, psk_flags: 1}, ipv4: nil)
  end
end
