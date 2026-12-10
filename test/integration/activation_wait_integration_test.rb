# frozen_string_literal: true

require "integration_helper"

# T13: waiting for activations against the real daemon, on the veth device.
# Its peer runs no DHCP server, so automatic IPv4 fails after dhcp_timeout.
class ActivationWaitIntegrationTest < NetworkManager::IntegrationTest
  PROFILE = "#{PROFILE_PREFIX}wait"
  ADDRESS = "10.77.0.10/24"
  STATIC = {addresses: [ADDRESS]}.freeze
  FAILING_DHCP = {method: :auto, dhcp_timeout: 2, may_fail: false}.freeze

  def setup
    super
    @nm = NetworkManager.connect
    @veth = @nm.device(VETH)
    assert wait_for { @veth.state == :disconnected }, "device is still busy"
  end

  def teardown
    @nm&.close
    super
  end

  def add_profile(ipv4: STATIC, interface_name: VETH)
    @nm.settings.add(type: :ethernet, id: PROFILE, interface_name: interface_name, persist: false,
      connection: {autoconnect: false}, ipv4: ipv4, ipv6: {method: :disabled})
  end

  # No polling here: everything must be readable as soon as the wait is over.
  def assert_up(active)
    assert_equal :activated, active.state
    assert_equal [ADDRESS], active.ip4_config&.addresses
    assert_equal [ADDRESS], @veth.ip4_config&.addresses
  end

  def test_wait_without_event_loop
    active = @nm.activate(add_profile, device: @veth)
    assert_same active, active.wait_until_activated
    assert_up active
    refute_predicate @nm, :running?
  end

  def test_activate_and_wait_while_the_event_loop_runs
    @nm.run_in_background
    @veth.ip4_config # fill the cache with values from before
    assert_up @nm.activate(add_profile, device: @veth, wait: true)
    assert_predicate @nm, :running?
  end

  def test_wait_in_a_callback
    results = Queue.new
    @nm.on_error { |error| results << error }
    @nm.settings.on(:connection_added) { |profile| results << @nm.activate(profile, wait: true) }
    @nm.run_in_background
    add_profile
    result = results.pop(timeout: 10)
    assert_instance_of NetworkManager::ActiveConnection, result
    assert_up result
  end

  def test_failure_has_a_reason
    error = assert_raises(NetworkManager::ActivationFailed) do
      @nm.activate(add_profile(ipv4: FAILING_DHCP), device: @veth, wait: true, timeout: 15)
    end
    assert_equal :ip_config_unavailable, error.reason
    assert_match(/#{PROFILE}/o, error.message)
  end

  def test_deactivation_during_the_wait
    active = @nm.activate(add_profile(ipv4: FAILING_DHCP.merge(dhcp_timeout: 20)), device: @veth)
    stopper = Thread.new do
      sleep 0.5
      active.deactivate
    end
    error = assert_raises(NetworkManager::ActivationFailed) { active.wait_until_activated(timeout: 10) }
    assert_equal :user_disconnected, error.reason
  ensure
    stopper&.join
  end

  def test_timeout_leaves_the_activation_running
    active = @nm.activate(add_profile(ipv4: FAILING_DHCP.merge(dhcp_timeout: 20)), device: @veth)
    error = assert_raises(NetworkManager::Timeout) { active.wait_until_activated(timeout: 0.5) }
    assert_match(/not activated within 0.5 s/, error.message)
    assert_equal :activating, active.state
  end

  def test_profile_for_a_missing_interface
    profile = add_profile(interface_name: "nmrb-missing0")
    error = assert_raises(NetworkManager::ActivationFailed) { @nm.activate(profile, wait: true) }
    assert_equal :no_suitable_device, error.reason
  end
end
