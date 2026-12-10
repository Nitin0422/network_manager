# frozen_string_literal: true

require "test_helper"

class ClientTest < Minitest::Test
  PATH = NetworkManager::Client::PATH
  IFACE = "org.freedesktop.NetworkManager"

  ROOT = {
    "Version" => "1.46.0",
    "State" => 70,
    "Connectivity" => 4,
    "ConnectivityCheckEnabled" => true,
    "NetworkingEnabled" => true,
    "WirelessEnabled" => true,
    "WirelessHardwareEnabled" => true,
    "PrimaryConnection" => "/org/freedesktop/NetworkManager/ActiveConnection/2",
    "ActiveConnections" => %w[/org/freedesktop/NetworkManager/ActiveConnection/2 /org/freedesktop/NetworkManager/ActiveConnection/3]
  }.freeze

  def bus_with_version(version, owners: [FakeBus::SERVICE])
    FakeBus.new(owners: owners).add_object(PATH, IFACE, "Version" => version)
  end

  def client(overrides = {})
    @bus = FakeBus.new.add_object(PATH, IFACE, ROOT.merge(overrides))
    NetworkManager::Client.connect(bus: @bus)
  end

  def test_connect_returns_client
    client = NetworkManager::Client.connect(bus: bus_with_version("1.46.0"))
    assert_instance_of NetworkManager::Client, client
    assert_equal PATH, client.path
    assert_equal "1.46.0", client.version
  end

  def test_module_connect_delegates_to_client
    assert_instance_of NetworkManager::Client, NetworkManager.connect(bus: bus_with_version("1.46.0"))
  end

  def test_minimum_version_is_accepted
    assert NetworkManager::Client.connect(bus: bus_with_version("1.30.0"))
  end

  def test_development_versions_are_compared
    assert NetworkManager::Client.connect(bus: bus_with_version("1.47.2-dev"))
  end

  def test_daemon_not_running_raises_and_closes_bus
    bus = bus_with_version("1.46.0", owners: [])
    error = assert_raises(NetworkManager::DaemonUnavailable) { NetworkManager::Client.connect(bus: bus) }
    assert_match(/not running/, error.message)
    assert_predicate bus, :closed?
  end

  def test_old_version_raises_unsupported_version
    bus = bus_with_version("1.28.4")
    error = assert_raises(NetworkManager::UnsupportedVersion) { NetworkManager::Client.connect(bus: bus) }
    assert_match(/1\.28\.4/, error.message)
    assert_match(/skip_version_check/, error.message)
    assert_predicate bus, :closed?
  end

  def test_unparseable_version_raises_unsupported_version
    assert_raises(NetworkManager::UnsupportedVersion) do
      NetworkManager::Client.connect(bus: bus_with_version("not-a-version"))
    end
  end

  def test_version_check_can_be_skipped
    client = NetworkManager::Client.connect(bus: bus_with_version("1.20.0"), skip_version_check: true)
    assert_equal "1.20.0", client.version
  end

  def test_settings_returns_the_profile_collection
    settings = client.settings
    assert_instance_of NetworkManager::Settings, settings
    assert_same @bus, settings.bus
  end

  # A client with one existing profile and one existing device.
  def activation_setup
    @client = client
    @profile = NetworkManager::Connection.new(@bus, "/settings/1")
    @device = NetworkManager::Device::Wired.new(@bus, "/devices/1")
    @bus.add_object(@profile.path, @profile.dbus_interface)
    @bus.add_object(@device.path, @device.dbus_interface)
  end

  def test_activate
    activation_setup
    requests = []
    @bus.on_method(PATH, IFACE, "ActivateConnection") do |*args|
      requests << args
      ["/active/9"]
    end

    assert_equal NetworkManager::ActiveConnection.new(@bus, "/active/9"), @client.activate(@profile, device: @device)
    @client.activate(@profile)
    assert_equal [%w[/settings/1 /devices/1 /], %w[/settings/1 / /]], requests
  end

  def test_activate_on_an_incompatible_device_raises_activation_failed
    activation_setup
    @bus.fail_method(PATH, IFACE, "ActivateConnection", "#{IFACE}.UnknownConnection", "not compatible")
    error = assert_raises(NetworkManager::ActivationFailed) { @client.activate(@profile, device: @device) }
    assert_equal ["not compatible", :no_suitable_device, "#{IFACE}.UnknownConnection"],
      [error.message, error.reason, error.dbus_name]
  end

  def test_activate_without_a_suitable_device_raises_activation_failed
    activation_setup
    @bus.fail_method(PATH, IFACE, "ActivateConnection", "#{IFACE}.UnknownDevice")
    assert_raises(NetworkManager::ActivationFailed) { @client.activate(@profile) }
  end

  def test_activate_with_a_missing_profile_or_device_raises_not_found
    activation_setup
    @bus.fail_method(PATH, IFACE, "ActivateConnection", "#{IFACE}.UnknownConnection")
    gone = NetworkManager::Connection.new(@bus, "/settings/gone")
    assert_raises(NetworkManager::NotFound) { @client.activate(gone, device: @device) }
    gone = NetworkManager::Device::Wired.new(@bus, "/devices/gone")
    assert_raises(NetworkManager::NotFound) { @client.activate(@profile, device: gone) }
  end

  def test_deactivate
    requested = nil
    active = NetworkManager::ActiveConnection.new(client.bus, "/active/9")
    @bus.on_method(PATH, IFACE, "DeactivateConnection") do |path|
      requested = path
      []
    end
    assert_nil NetworkManager::Client.new(@bus).deactivate(active)
    assert_equal "/active/9", requested
  end

  def test_event_loop_is_controlled_through_the_client
    nm = client
    refute_predicate nm, :running?
    nm.run_in_background
    assert_predicate nm, :running?
    assert_equal true, nm.stop
    refute_predicate nm, :running?
  end

  def test_run_blocks_until_stop
    nm = client
    thread = Thread.new { nm.run }
    Thread.pass until nm.running?
    assert_nil thread.join(0.05), "run returned early"
    nm.stop
    assert thread.join(1), "run did not return"
  end

  def test_close_stops_the_event_loop
    nm = client
    nm.run_in_background
    nm.close
    refute_predicate nm, :running?
    assert_predicate @bus, :closed?
  end

  def test_close_closes_bus
    bus = bus_with_version("1.46.0")
    NetworkManager::Client.connect(bus: bus).close
    assert_predicate bus, :closed?
  end

  def test_state_and_connectivity_as_symbols
    nm = client
    assert_equal :connected_global, nm.state
    assert_equal :full, nm.connectivity
  end

  def test_unknown_state_is_returned_raw
    assert_equal 99, client("State" => 99).state
  end

  def test_boolean_flags
    nm = client("WirelessHardwareEnabled" => false)
    assert_predicate nm, :networking_enabled?
    assert_predicate nm, :wireless_enabled?
    refute_predicate nm, :wireless_hardware_enabled?
    assert_predicate nm, :connectivity_check_enabled?
  end

  def test_primary_and_active_connections_are_proxies
    nm = client
    assert_equal NetworkManager::ActiveConnection.new(@bus, ROOT["PrimaryConnection"]), nm.primary_connection
    assert_equal ROOT["ActiveConnections"], nm.active_connections.map(&:path)
    assert(nm.active_connections.all?(NetworkManager::ActiveConnection))
  end

  def test_no_primary_connection_is_nil
    assert_nil client("PrimaryConnection" => "/").primary_connection
  end

  def test_check_connectivity_calls_daemon
    nm = client
    @bus.on_method(PATH, IFACE, "CheckConnectivity") { [2] }
    assert_equal :portal, nm.check_connectivity
  end

  def test_disabling_networking_calls_enable
    nm = client
    enabled = []
    @bus.on_method(PATH, IFACE, "Enable") { |value|
      enabled << value
      []
    }
    nm.networking_enabled = false
    assert_equal [false], enabled
    assert_equal [:call, PATH, IFACE, "Enable", "b", false], @bus.calls.last
  end

  def test_setting_networking_to_current_value_is_a_noop
    nm = client
    @bus.fail_method(PATH, IFACE, "Enable", "org.freedesktop.NetworkManager.AlreadyEnabledOrDisabled")
    nm.networking_enabled = true
    assert_empty @bus.calls_of(:call)
  end

  def test_concurrent_change_to_requested_value_is_ignored
    nm = client
    @bus.fail_method(PATH, IFACE, "Enable", "org.freedesktop.NetworkManager.AlreadyEnabledOrDisabled")
    nm.networking_enabled = false # no error
  end

  def test_wireless_enabled_writes_property
    nm = client
    nm.wireless_enabled = false
    assert_equal [:set, PATH, IFACE, "WirelessEnabled", "b", false], @bus.calls.last
    refute_predicate nm, :wireless_enabled?
  end

  def test_setters_reject_non_booleans
    nm = client
    assert_raises(ArgumentError) { nm.wireless_enabled = "off" }
    assert_raises(ArgumentError) { nm.networking_enabled = nil }
  end

  def test_permission_denied_is_raised_with_hint
    nm = client
    @bus.fail_method(PATH, IFACE, "Enable", "org.freedesktop.NetworkManager.PermissionDenied", "Not authorized to enable/disable networking")
    error = assert_raises(NetworkManager::PermissionDenied) { nm.networking_enabled = false }
    assert_match(/Not authorized/, error.message)
    assert_match(/Permissions" section of the network_manager README/, error.message)
  end

  def test_permissions_as_symbols
    nm = client
    @bus.on_method(PATH, IFACE, "GetPermissions") do
      [{"org.freedesktop.NetworkManager.enable-disable-wifi" => "yes",
        "org.freedesktop.NetworkManager.sleep-wake" => "no",
        "org.freedesktop.NetworkManager.reload" => "auth"}]
    end
    assert_equal({"org.freedesktop.NetworkManager.enable-disable-wifi" => :yes,
                  "org.freedesktop.NetworkManager.sleep-wake" => :no,
                  "org.freedesktop.NetworkManager.reload" => :auth}, nm.permissions)
    assert nm.permitted?(:enable_disable_wifi)
    assert nm.permitted?("org.freedesktop.NetworkManager.enable-disable-wifi")
    assert nm.permitted?("enable-disable-wifi")
    refute nm.permitted?(:sleep_wake)
    refute nm.permitted?(:reload), ":auth is not permitted without authentication"
    refute nm.permitted?(:no_such_action)
  end
end
