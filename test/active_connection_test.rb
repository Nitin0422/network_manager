# frozen_string_literal: true

require "test_helper"

class ActiveConnectionTest < Minitest::Test
  PATH = "/org/freedesktop/NetworkManager/ActiveConnection/7"
  IFACE = "org.freedesktop.NetworkManager.Connection.Active"

  def setup
    @bus = FakeBus.new.add_object(PATH, IFACE,
      "Id" => "office", "Uuid" => "u-1", "Type" => "802-3-ethernet", "State" => 2, "Default" => true)
    @active = NetworkManager::ActiveConnection.new(@bus, PATH)
  end

  def test_reads_properties
    assert_equal "office", @active.id
    assert_equal "u-1", @active.uuid
    assert_equal :ethernet, @active.type
    assert_equal :activated, @active.state
    assert_predicate @active, :default?
  end

  def test_unknown_state_is_returned_raw
    @bus.change_silently(PATH, IFACE, "State", 9)
    assert_equal 9, @active.state
  end

  def test_other_types_are_symbols_too
    @bus.change_silently(PATH, IFACE, "Type", "wireguard")
    assert_equal :wireguard, @active.type
  end

  def test_state_is_deactivated_once_the_object_is_gone
    gone = NetworkManager::ActiveConnection.new(@bus, "/gone")
    assert_equal :deactivated, gone.state
    assert_nil gone.state_reason
    assert_raises(NetworkManager::NotFound) { gone.id }
  end

  def test_vpn
    @bus.change_silently(PATH, IFACE, "Vpn", true)
    assert_equal true, @active.vpn?
  end

  def test_connection
    @bus.change_silently(PATH, IFACE, "Connection", "/settings/1")
    assert_equal NetworkManager::Connection.new(@bus, "/settings/1"), @active.connection
    @bus.change_silently(PATH, IFACE, "Connection", "/")
    assert_nil @active.connection
  end

  def test_devices_and_state_reason
    @bus.add_object("/dev/1", NetworkManager::Device.dbus_interface, "DeviceType" => 1, "StateReason" => [120, 7])
    @bus.change_silently(PATH, IFACE, "Devices", ["/dev/1"])
    assert_equal [NetworkManager::Device::Wired.new(@bus, "/dev/1")], @active.devices
    assert_equal :no_secrets, @active.state_reason

    @bus.change_silently(PATH, IFACE, "Devices", [])
    assert_nil @active.state_reason
  end

  def test_ip_configs
    @bus.add_object("/ip4", NetworkManager::IPConfig::IPv4.dbus_interface, "AddressData" => [{"address" => "10.0.0.5", "prefix" => 24}])
    @bus.add_object("/ip6", NetworkManager::IPConfig::IPv6.dbus_interface, "AddressData" => [])
    @bus.change_silently(PATH, IFACE, "Ip4Config", "/ip4")
    @bus.change_silently(PATH, IFACE, "Ip6Config", "/ip6")
    assert_equal ["10.0.0.5/24"], @active.ip4_config.addresses
    assert_nil @active.ip6_config, "no addresses"

    @bus.change_silently(PATH, IFACE, "Ip4Config", "/")
    assert_nil @active.ip4_config
  end

  def test_deactivate
    requested = nil
    @bus.on_method(NetworkManager::Client::PATH, "org.freedesktop.NetworkManager", "DeactivateConnection") do |path|
      requested = path
      []
    end
    assert_nil @active.deactivate
    assert_equal PATH, requested
  end

  def test_deactivate_when_not_active
    @bus.fail_method(NetworkManager::Client::PATH, "org.freedesktop.NetworkManager", "DeactivateConnection",
      "org.freedesktop.NetworkManager.ConnectionNotActive")
    assert_raises(NetworkManager::InvalidState) { @active.deactivate }
  end
end
