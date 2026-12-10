# frozen_string_literal: true

require "integration_helper"

# T7: devices and IP configuration against the real daemon. Activations only
# use harness devices, with never-default so the machine's routing is untouched.
class DeviceIntegrationTest < NetworkManager::IntegrationTest
  PROFILE = "#{PROFILE_PREFIX}dev"

  def setup
    super
    @nm = NetworkManager.connect
  end

  def teardown
    veth = @nm&.device(VETH)
    veth.autoconnect = true if veth && !veth.autoconnect? # Disconnect turns it off
    dummy = @nm&.device(DUMMY)
    dummy.managed = true if dummy && !dummy.managed?
    @nm&.close
    super
  end

  def test_harness_devices_have_expected_classes
    assert_instance_of NetworkManager::Device::Wired, @nm.device(VETH)
    assert_equal :veth, @nm.device(VETH).type
    assert_instance_of NetworkManager::Device::Wireless, @nm.device(WIFI_CLIENT)
    assert_equal :wifi, @nm.device(WIFI_CLIENT).type
    assert_instance_of NetworkManager::Device::Generic, @nm.device(DUMMY)
    assert_equal :dummy, @nm.device(DUMMY).type
  end

  def test_devices_match_nmcli
    expected = nmcli("-g", "DEVICE", "device").lines.map(&:strip).sort
    assert_equal expected, @nm.devices.map(&:interface).sort
  end

  def test_hw_address_matches_sysfs
    assert_equal File.read("/sys/class/net/#{VETH}/address").strip.upcase, @nm.device(VETH).hw_address
  end

  def test_missing_device_is_nil
    assert_nil @nm.device("nmrb-missing0")
  end

  def test_unconfigured_device_has_no_ip_config
    assert_nil @nm.device(DUMMY).ip4_config
  end

  def test_ip_config_of_activated_profile_and_disconnect
    activate_test_profile
    veth = @nm.device(VETH)

    assert_equal :activated, veth.state
    assert_equal PROFILE, veth.active_connection.id
    assert_includes veth.available_connections.map(&:id), PROFILE

    # NetworkManager publishes IP config up to ~200 ms after reporting :activated.
    assert wait_for { veth.ip4_config }, "IPv4 config did not appear"
    config = veth.ip4_config
    assert_equal ["10.88.0.5/24"], config.addresses
    assert_nil config.gateway, "never-default drops the gateway"
    assert_equal ["9.9.9.9"], config.dns
    assert_includes config.searches, "nmrb.test"
    assert_includes config.routes, {dest: "10.89.0.0/16", next_hop: "10.88.0.1", metric: 50}
    assert_nil veth.ip6_config, "IPv6 is disabled in the profile"

    veth.disconnect
    assert wait_for { veth.state == :disconnected }, "device did not disconnect"
    assert_equal :user_requested, veth.state_reason
    assert_nil veth.active_connection
    assert wait_for { veth.ip4_config.nil? }, "IPv4 config was not cleared" # same lag as on activation
    refute_predicate veth, :autoconnect?, "NetworkManager blocks autoconnect after a manual disconnect"
  end

  def test_managed_can_be_toggled
    dummy = @nm.device(DUMMY)
    dummy.managed = false
    assert wait_for { dummy.state == :unmanaged }, "device did not become unmanaged"
    dummy.managed = true
    assert wait_for { dummy.state != :unmanaged }, "device did not become managed again"
  end

  def test_autoconnect_can_be_toggled
    veth = @nm.device(VETH)
    veth.autoconnect = false
    refute_predicate veth, :autoconnect?
    veth.autoconnect = true
    assert_predicate veth, :autoconnect?
  end

  private

  def activate_test_profile
    nmcli("connection", "add", "type", "ethernet", "ifname", VETH, "con-name", PROFILE,
      "connection.autoconnect", "no", "ipv4.method", "manual", "ipv4.addresses", "10.88.0.5/24",
      "ipv4.gateway", "10.88.0.1", "ipv4.never-default", "yes", "ipv4.dns", "9.9.9.9",
      "ipv4.dns-search", "nmrb.test", "ipv4.routes", "10.89.0.0/16 10.88.0.1 50", "ipv6.method", "disabled")
    nmcli("connection", "up", PROFILE)
  end

  def wait_for(timeout: 10)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    until yield
      return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.2
    end
    true
  end
end
