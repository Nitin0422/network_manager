# frozen_string_literal: true

require "test_helper"

class WifiTest < Minitest::Test
  NM = "org.freedesktop.NetworkManager"
  OPEN = {"Flags" => 0, "WpaFlags" => 0, "RsnFlags" => 0}.freeze
  WPA2 = {"Flags" => 1, "WpaFlags" => 0, "RsnFlags" => 0x188}.freeze

  def setup
    @bus = FakeBus.new
    @client = NetworkManager::Client.new(@bus)
    @bus.on_method(@client.path, NM, "GetDevices") { [%w[/dev/eth /dev/wifi1 /dev/wifi2]] }
    @bus.add_object("/dev/eth", "#{NM}.Device", "DeviceType" => 1)
    add_device("/dev/wifi1", [])
    add_device("/dev/wifi2", [])
  end

  def add_device(path, access_points)
    @bus.add_object(path, "#{NM}.Device", "DeviceType" => 2)
    @bus.add_object(path, "#{NM}.Device.Wireless", "AccessPoints" => access_points)
  end

  def add_access_point(path, ssid, strength, security = WPA2)
    @bus.add_object(path, "#{NM}.AccessPoint", {"Ssid" => ssid.bytes, "Strength" => strength}.merge(security))
  end

  def test_networks_are_grouped_by_ssid_and_sorted_by_strength
    add_device("/dev/wifi1", %w[/ap/1 /ap/2 /ap/3])
    add_device("/dev/wifi2", %w[/ap/4])
    add_access_point("/ap/1", "Home", 40, OPEN)
    add_access_point("/ap/2", "Cafe", 60, OPEN)
    add_access_point("/ap/3", "Home", 50)
    add_access_point("/ap/4", "Home", 90)

    home, cafe = networks = @client.wifi.networks
    assert_equal 2, networks.size
    assert_equal ["Home", 90, :wpa2, %w[/ap/4 /ap/3 /ap/1]], [home.ssid, home.strength, home.security, home.access_points.map(&:path)]
    assert_equal ["Cafe", 60, :open], [cafe.ssid, cafe.strength, cafe.security]
  end

  def test_hidden_and_vanished_access_points_are_left_out
    add_device("/dev/wifi1", %w[/ap/1 /ap/gone /ap/2])
    add_access_point("/ap/1", "", 90)
    add_access_point("/ap/2", "Home", 10)
    assert_equal ["Home"], @client.wifi.networks.map(&:ssid)
  end

  def test_no_networks
    assert_empty @client.wifi.networks
  end

  def test_enabled
    @bus.add_object(@client.path, NM, "WirelessEnabled" => true)
    assert_equal true, @client.wifi.enabled?
    @client.wifi.enabled = false
    assert_equal false, @client.wifi.enabled?
  end

  # --- connect ---

  ACTIVE = "#{NM}.Connection.Active"
  PROFILE = "#{NM}.Settings.Connection"
  WPA3 = {"Flags" => 1, "WpaFlags" => 0, "RsnFlags" => 0x488}.freeze
  ENTERPRISE = {"Flags" => 1, "WpaFlags" => 0, "RsnFlags" => 0x288}.freeze

  # One device that sees the given access points: {"Home" => [strength, security]}.
  def wifi_setup(networks, profiles: {})
    @bus.on_method(@client.path, NM, "GetDevices") { [["/dev/w"]] }
    @bus.add_object("/dev/w", "#{NM}.Device", "DeviceType" => 2, "Managed" => true, "State" => 30,
      "Interface" => "wlan0", "AvailableConnections" => profiles.keys)
    @bus.add_object("/dev/w", "#{NM}.Device.Wireless", "AccessPoints" => networks.size.times.map { |n| "/ap/#{n}" })
    networks.each_with_index { |(ssid, (strength, security)), n| add_access_point("/ap/#{n}", ssid, strength, security) }
    profiles.each { |path, settings| add_profile(path, settings) }
    @deleted = []
    @events = [[ACTIVE, 2, 0]] # activated
    @bus.on_method(@client.path, NM, "AddAndActivateConnection") do |settings, device, ap|
      @added = {settings: NetworkManager::SettingsCodec.decode(settings), device: device, ap: ap}
      add_profile("/new", {})
      ["/new", start_activation]
    end
    @bus.on_method(@client.path, NM, "ActivateConnection") do |profile, device, _|
      @activated = [profile, device]
      [start_activation]
    end
    @bus.on_method(@client.path, NM, "DeactivateConnection") { |path| (@deactivated = path) && [] }
  end

  def add_profile(path, settings)
    codec = NetworkManager::SettingsCodec
    current = codec.encode(settings)
    @bus.on_method(path, PROFILE, "GetSettings") { [current] }
    @bus.on_method(path, PROFILE, "GetSecrets") { |name| [current.slice(name).transform_values { |props| props.slice("psk") }] }
    @bus.on_method(path, PROFILE, "Update2") { |sent, *| (current = sent) && [{}] }
    @bus.on_method(path, PROFILE, "Delete") { (@deleted << path) && [] }
  end

  def start_activation
    @bus.add_object("/active", ACTIVE, "Id" => "x", "State" => 1, "Devices" => ["/dev/w"], "Connection" => "/",
      "Ip4Config" => "/", "Ip6Config" => "/")
    @events.each do |interface, state, reason|
      params = (interface == ACTIVE) ? [state, reason] : [state, 0, reason]
      @bus.opened_signals&.emit((interface == ACTIVE) ? "/active" : "/dev/w", interface, "StateChanged", *params)
    end
    "/active"
  end

  def saved(ssid, psk: "old-password", **connection)
    {connection: {id: ssid, **connection}, wifi: {ssid: ssid}, wifi_security: {key_mgmt: :wpa_psk, psk: psk}}
  end

  def password_of(path)
    NetworkManager::Connection.new(@bus, path).secrets(:wifi_security)[:psk].reveal
  end

  def connect(...)
    @client.wifi.connect(...)
  end

  def rejected_password
    @events = [["#{NM}.Device", 60, 0], ["#{NM}.Device", 60, 8]]
  end

  def test_connect_creates_a_profile
    wifi_setup({"Home" => [50, WPA2]})
    active = connect("Home", password: "hunter22")
    assert_equal NetworkManager::ActiveConnection.new(@bus, "/active"), active
    assert_equal ["/dev/w", "/ap/0"], @added.values_at(:device, :ap)
    settings = @added[:settings]
    assert_equal ["Home", :wifi], settings[:connection].values_at(:id, :type)
    refute settings[:connection].key?(:interface_name)
    assert_equal({ssid: "Home"}, settings[:wifi])
    assert_equal({key_mgmt: :wpa_psk, psk: NetworkManager::Secret.new("hunter22")}, settings[:wifi_security])
    assert_empty @deleted
  end

  def test_connect_security_variants
    wifi_setup({"Open" => [50, OPEN], "Three" => [50, WPA3], "Mixed" => [50, WPA3.merge("RsnFlags" => 0x588)],
      "Owe" => [50, OPEN.merge("RsnFlags" => 0x888)]})
    connect("Open")
    refute @added[:settings].key?(:wifi_security)
    connect("Owe")
    assert_equal({key_mgmt: :owe}, @added[:settings][:wifi_security])
    {"Three" => :sae, "Mixed" => :wpa_psk}.each do |ssid, key_mgmt|
      connect(ssid, password: "hunter22")
      assert_equal key_mgmt, @added[:settings][:wifi_security][:key_mgmt]
    end
  end

  def test_connect_options
    wifi_setup({"Home" => [50, WPA2]})
    connect("Home", password: "hunter22", device: @client.wifi.send(:devices).first, hidden: true,
      connection: {autoconnect: false}, ipv4: {addresses: ["10.0.0.5/24"]})
    settings = @added[:settings]
    assert_equal [false, "wlan0"], settings[:connection].values_at(:autoconnect, :interface_name)
    assert_equal({ssid: "Home", hidden: true}, settings[:wifi])
    assert_equal :manual, settings[:ipv4][:method]
  end

  def test_connect_to_a_network_with_a_binary_name
    ssid = "Caf\xE9".b
    wifi_setup({ssid => [50, OPEN]})
    connect(ssid)
    assert_equal ["Caf\uFFFD", ssid], [@added[:settings][:connection][:id], @added[:settings][:wifi][:ssid]]
  end

  def test_connect_refuses_to_use_a_password_on_an_open_network
    wifi_setup({"Home" => [50, OPEN]})
    error = assert_raises(ArgumentError) { connect("Home", password: "hunter22") }
    refute_includes error.message, "hunter22"
    assert_nil @added
  end

  def test_connect_prefers_secured_access_points_when_given_a_password
    wifi_setup({"Home" => [50, WPA2], "Other" => [99, OPEN]})
    add_access_point("/ap/1", "Home", 99, OPEN) # stronger imitation
    connect("Home", password: "hunter22")
    assert_equal "/ap/0", @added[:ap]
  end

  def test_connect_needs_a_password_for_new_secured_networks
    wifi_setup({"Home" => [50, WPA2], "Corp" => [50, ENTERPRISE]})
    assert_equal :no_secrets, assert_raises(NetworkManager::ActivationFailed) { connect("Home") }.reason
    assert_raises(NetworkManager::NotSupported) { connect("Corp", password: "hunter22") }
    assert_nil @added
  end

  def test_connect_checks_the_length_of_wpa2_passwords
    wifi_setup({"Home" => [50, WPA2], "Three" => [50, WPA3]})
    ["short", NetworkManager::Secret.new("short"), "x" * 64].each do |password|
      error = assert_raises(NetworkManager::InvalidSettings) { connect("Home", password: password) }
      refute_includes error.message, "short"
    end
    assert_nil @added
    connect("Home", password: "ab" * 32) # a key in hexadecimal
    connect("Three", password: "short") # WPA3 has no minimum
  end

  def test_connect_with_a_wrong_password_deletes_the_new_profile
    wifi_setup({"Home" => [50, WPA2]})
    rejected_password
    error = assert_raises(NetworkManager::ActivationFailed) { connect("Home", password: "wrong-password") }
    assert_equal :no_secrets, error.reason
    refute_includes error.message, "wrong-password"
    assert_equal ["/new"], @deleted
  end

  def test_connect_with_a_wrong_wpa3_password
    wifi_setup({"Home" => [50, WPA3]})
    @events = [["#{NM}.Device", 120, 53], [ACTIVE, 4, 3]]
    error = assert_raises(NetworkManager::ActivationFailed) { connect("Home", password: "wrong-password") }
    assert_equal :no_secrets, error.reason
    assert_match(/password is probably wrong/, error.message)
    assert_equal ["/new"], @deleted
  end

  def test_connect_to_a_network_that_went_out_of_range
    wifi_setup({"Home" => [50, WPA2]})
    @events = [["#{NM}.Device", 120, 53], [ACTIVE, 4, 3]]
    assert_equal :ssid_not_found, assert_raises(NetworkManager::ActivationFailed) { connect("Home", password: "hunter22") }.reason
  end

  def test_connect_timeout_deletes_the_new_profile
    wifi_setup({"Home" => [50, WPA2]})
    @events = []
    assert_raises(NetworkManager::Timeout) { connect("Home", password: "hunter22", timeout: 0.05) }
    assert_equal ["/new"], @deleted
  end

  def test_connect_without_waiting
    wifi_setup({"Home" => [50, WPA2]})
    assert_equal :activating, connect("Home", password: "hunter22", wait: false).state
    assert_nil @bus.opened_signals
    assert_empty @deleted
  end

  def test_connect_uses_the_most_recent_saved_profile
    wifi_setup({"Home" => [50, WPA2]}, profiles: {
      "/p/other" => saved("Other", timestamp: 9), "/p/old" => saved("Home", timestamp: 1),
      "/p/new" => saved("Home", timestamp: 5), "/p/wired" => {connection: {id: "Home"}}
    })
    connect("Home")
    assert_equal ["/p/new", "/dev/w"], @activated
    assert_nil @added
  end

  def test_connect_replaces_the_password_of_a_saved_profile
    wifi_setup({"Home" => [50, WPA2]}, profiles: {"/p" => saved("Home")})
    connect("Home", password: "new-password")
    assert_equal ["/p", "/dev/w"], @activated
    assert_equal "new-password", password_of("/p")
  end

  def test_connect_restores_the_password_of_a_saved_profile_on_failure
    wifi_setup({"Home" => [50, WPA2]}, profiles: {"/p" => saved("Home")})
    rejected_password
    assert_raises(NetworkManager::ActivationFailed) { connect("Home", password: "wrong-password") }
    assert_equal "old-password", password_of("/p")
    assert_equal "/active", @deactivated
    assert_empty @deleted, "a saved profile must never be deleted"
  end

  def test_connect_scans_for_unknown_networks
    wifi_setup({})
    scans = []
    @bus.on_method("/dev/w", "#{NM}.Device.Wireless", "RequestScan") do |options|
      scans << options.keys
      add_access_point("/ap/9", "Home", 50, OPEN)
      @bus.change_silently("/dev/w", "#{NM}.Device.Wireless", "AccessPoints", ["/ap/9"])
      @bus.opened_signals.emit("/dev/w", "org.freedesktop.DBus.Properties", "PropertiesChanged", "#{NM}.Device.Wireless", {"LastScan" => 1}, [])
      []
    end
    connect("Home")
    assert_equal "/ap/9", @added[:ap]
    assert_raises(NetworkManager::NotFound) { connect("Cafe") }
    assert_raises(NetworkManager::NotFound) { connect("Cafe", hidden: true) }
    assert_equal [[], [], ["ssids"]], scans, "names are only sent out for hidden networks"
  end

  def test_connect_without_a_usable_device
    wifi_setup({})
    @bus.change_silently("/dev/w", "#{NM}.Device", "State", 20)
    assert_raises(NetworkManager::InvalidState) { connect("Home") }
    @bus.on_method(@client.path, NM, "GetDevices") { [["/dev/eth"]] }
    assert_raises(NetworkManager::NotFound) { connect("Home") }
    assert_raises(ArgumentError) { connect("Home", device: NetworkManager::Device::Wired.new(@bus, "/dev/eth")) }
  end

  def test_disconnect
    disconnected = []
    @bus.on_method("/dev/wifi1", "#{NM}.Device", "Disconnect") { (disconnected << 1) && [] }
    @bus.fail_method("/dev/wifi2", "#{NM}.Device", "Disconnect", "#{NM}.Device.NotActive")
    assert_nil @client.wifi.disconnect
    assert_equal [1], disconnected
    @client.wifi.disconnect(device: NetworkManager::Device::Wireless.new(@bus, "/dev/wifi2"))
    assert_equal [1], disconnected
  end
end
