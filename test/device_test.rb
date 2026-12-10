# frozen_string_literal: true

require "test_helper"

class DeviceTest < Minitest::Test
  NM_PATH = NetworkManager::Client::PATH
  NM_IFACE = "org.freedesktop.NetworkManager"
  DEVICE = "org.freedesktop.NetworkManager.Device"
  WIRED = "org.freedesktop.NetworkManager.Device.Wired"
  WIRELESS = "org.freedesktop.NetworkManager.Device.Wireless"
  IP4 = "org.freedesktop.NetworkManager.IP4Config"
  IP6 = "org.freedesktop.NetworkManager.IP6Config"

  def path(n) = "/org/freedesktop/NetworkManager/Devices/#{n}"

  def device_props(overrides = {})
    {
      "Interface" => "eth0", "IpInterface" => "eth0", "Driver" => "e1000e", "DeviceType" => 1,
      "State" => 100, "StateReason" => [100, 0], "Managed" => true, "Autoconnect" => true,
      "HwAddress" => "AA:BB:CC:DD:EE:FF", "Mtu" => 1500,
      "ActiveConnection" => "/org/freedesktop/NetworkManager/ActiveConnection/1",
      "AvailableConnections" => ["/org/freedesktop/NetworkManager/Settings/1"],
      "Ip4Config" => "/org/freedesktop/NetworkManager/IP4Config/1",
      "Ip6Config" => "/org/freedesktop/NetworkManager/IP6Config/1"
    }.merge(overrides)
  end

  def setup
    @bus = FakeBus.new
    @bus.add_object(NM_PATH, NM_IFACE, "Version" => "1.46.0")
    @bus.add_object(path(1), DEVICE, device_props)
    @bus.add_object(path(1), WIRED, "Speed" => 1000, "PermHwAddress" => "AA:BB:CC:00:00:01")
    @bus.add_object(path(2), DEVICE, device_props("Interface" => "wlan0", "IpInterface" => "wlan0", "DeviceType" => 2))
    @bus.add_object(path(2), WIRELESS, "Mode" => 2, "Bitrate" => 866_700, "PermHwAddress" => "AA:BB:CC:00:00:02")
    @bus.add_object(path(3), DEVICE, device_props("Interface" => "dummy0", "IpInterface" => "dummy0", "DeviceType" => 22,
      "State" => 30, "StateReason" => [30, 39], "ActiveConnection" => "/", "Ip4Config" => "/", "Ip6Config" => "/"))
    @bus.add_object(path(4), DEVICE, device_props("Interface" => "veth0", "IpInterface" => "veth0", "DeviceType" => 20))
    @bus.add_object(path(4), WIRED, "Speed" => 10_000, "PermHwAddress" => "")
    @bus.add_object("/org/freedesktop/NetworkManager/IP4Config/1", IP4,
      "AddressData" => [{"address" => "10.0.0.5", "prefix" => 24}],
      "Gateway" => "10.0.0.1",
      "RouteData" => [{"dest" => "10.1.0.0", "prefix" => 16, "next-hop" => "10.0.0.1", "metric" => 50},
        {"dest" => "10.0.0.0", "prefix" => 24, "metric" => 100, "table" => 254}],
      "NameserverData" => [{"address" => "1.1.1.1"}], "Domains" => ["corp.test"], "Searches" => ["corp.test"])
    @bus.add_object("/org/freedesktop/NetworkManager/IP6Config/1", IP6,
      "AddressData" => [{"address" => "fd00::5", "prefix" => 64}], "Gateway" => "",
      "RouteData" => [], "Nameservers" => [IPAddr.new("2606:4700:4700::1111").hton.bytes], "Domains" => [], "Searches" => [])
    @bus.on_method(NM_PATH, NM_IFACE, "GetDevices") { [[path(1), path(2), path(3), path(4)]] }
    @nm = NetworkManager::Client.connect(bus: @bus)
  end

  def device(n) = NetworkManager::Device.for(@bus, path(n))

  def test_device_types_map_to_subclasses
    assert_equal [NetworkManager::Device::Wired, NetworkManager::Device::Wireless,
      NetworkManager::Device::Generic, NetworkManager::Device::Wired], @nm.devices.map(&:class)
    assert_equal %i[ethernet wifi dummy veth], @nm.devices.map(&:type)
  end

  def test_unknown_device_type_is_generic_with_raw_type
    @bus.add_object(path(9), DEVICE, device_props("DeviceType" => 99))
    assert_instance_of NetworkManager::Device::Generic, device(9)
    assert_equal 99, device(9).type
  end

  def test_common_properties
    eth = device(1)
    assert_equal "eth0", eth.interface
    assert_equal "eth0", eth.ip_interface
    assert_equal "e1000e", eth.driver
    assert_equal :activated, eth.state
    assert_equal :none, eth.state_reason
    assert_predicate eth, :managed?
    assert_predicate eth, :autoconnect?
    assert_equal "AA:BB:CC:DD:EE:FF", eth.hw_address
    assert_equal 1500, eth.mtu
  end

  def test_state_reason_symbols
    assert_equal :disconnected, device(3).state
    assert_equal :user_requested, device(3).state_reason
    @bus.change_silently(path(3), DEVICE, "StateReason", [120, 53])
    assert_equal :ssid_not_found, device(3).state_reason
    @bus.change_silently(path(3), DEVICE, "StateReason", [120, 500])
    assert_equal 500, device(3).state_reason
  end

  def test_wired_and_wireless_specific_properties
    assert_equal 1000, device(1).speed
    assert_equal "AA:BB:CC:00:00:01", device(1).permanent_hw_address
    assert_equal :infrastructure, device(2).mode
    assert_equal 866_700, device(2).bitrate
    assert_equal "AA:BB:CC:00:00:02", device(2).permanent_hw_address
  end

  def test_active_and_available_connections
    assert_equal NetworkManager::ActiveConnection.new(@bus, "/org/freedesktop/NetworkManager/ActiveConnection/1"), device(1).active_connection
    assert_equal [NetworkManager::Connection.new(@bus, "/org/freedesktop/NetworkManager/Settings/1")], device(1).available_connections
    assert_nil device(3).active_connection
  end

  def test_ipv4_config
    config = device(1).ip4_config
    assert_instance_of NetworkManager::IPConfig::IPv4, config
    assert_equal ["10.0.0.5/24"], config.addresses
    assert_equal "10.0.0.1", config.gateway
    assert_equal ["1.1.1.1"], config.dns
    assert_equal ["corp.test"], config.searches
    assert_equal ["corp.test"], config.domains
    assert_equal [{dest: "10.1.0.0/16", next_hop: "10.0.0.1", metric: 50},
      {dest: "10.0.0.0/24", metric: 100, table: 254}], config.routes
  end

  def test_ipv6_config
    config = device(1).ip6_config
    assert_instance_of NetworkManager::IPConfig::IPv6, config
    assert_equal ["fd00::5/64"], config.addresses
    assert_nil config.gateway, "empty gateway string becomes nil"
    assert_equal ["2606:4700:4700::1111"], config.dns
  end

  def test_ip_config_is_nil_without_config_object
    assert_nil device(3).ip4_config
    assert_nil device(3).ip6_config
  end

  def test_ip_config_is_nil_without_addresses
    @bus.change_silently("/org/freedesktop/NetworkManager/IP4Config/1", IP4, "AddressData", [])
    assert_nil device(1).ip4_config
  end

  def test_disconnect_calls_daemon
    disconnected = false
    @bus.on_method(path(1), DEVICE, "Disconnect") {
      disconnected = true
      []
    }
    assert_nil device(1).disconnect
    assert disconnected
  end

  def test_disconnect_inactive_device_raises_invalid_state
    @bus.fail_method(path(3), DEVICE, "Disconnect", "org.freedesktop.NetworkManager.Device.NotActive")
    assert_raises(NetworkManager::InvalidState) { device(3).disconnect }
  end

  def test_managed_and_autoconnect_are_writable
    eth = device(1)
    eth.managed = false
    assert_equal [:set, path(1), DEVICE, "Managed", "b", false], @bus.calls.last
    eth.autoconnect = false
    assert_equal [:set, path(1), DEVICE, "Autoconnect", "b", false], @bus.calls.last
    refute_predicate eth, :managed?
    refute_predicate eth, :autoconnect?
    assert_raises(ArgumentError) { eth.managed = "no" }
  end

  def test_device_by_interface_name
    @bus.on_method(NM_PATH, NM_IFACE, "GetDeviceByIpIface") { |name| (name == "wlan0") ? [path(2)] : raise(NetworkManager::NotFound) }
    assert_equal device(2), @nm.device("wlan0")
    assert_instance_of NetworkManager::Device::Wireless, @nm.device("wlan0")
  end

  def test_device_falls_back_to_kernel_interface_name
    @bus.change_silently(path(1), DEVICE, "IpInterface", "ppp0")
    @bus.on_method(NM_PATH, NM_IFACE, "GetDeviceByIpIface") { raise NetworkManager::NotFound }
    assert_equal device(1), @nm.device("eth0")
  end

  def test_missing_device_is_nil
    @bus.on_method(NM_PATH, NM_IFACE, "GetDeviceByIpIface") { raise NetworkManager::NotFound }
    assert_nil @nm.device("nope0")
  end

  def test_inspect_shows_interface
    assert_equal "#<NetworkManager::Device::Wired eth0 #{path(1)}>", device(1).inspect
  end
end
