# frozen_string_literal: true

require "integration_helper"

# T10: activating and deactivating profiles against the real daemon. Uses the
# veth device: NetworkManager doesn't allow Ethernet profiles on dummy devices.
# No profile has a gateway, so the machine's routing is untouched.
class ActivationIntegrationTest < NetworkManager::IntegrationTest
  PROFILE = "#{PROFILE_PREFIX}eth"
  ADDRESS = "10.77.0.5/24"

  def setup
    super
    @nm = NetworkManager.connect
    @veth = @nm.device(VETH)
  end

  def teardown
    @nm&.close
    super
  end

  def add_profile(interface_name: VETH)
    @nm.settings.add(type: :ethernet, id: PROFILE, interface_name: interface_name, persist: false,
      connection: {autoconnect: false}, ipv4: {addresses: [ADDRESS]}, ipv6: {method: :disabled})
  end

  # Also checkpoint M2: inspect, create, activate, read IP config, deactivate, delete.
  def test_full_lifecycle
    assert_equal :disconnected, @veth.state
    profile = add_profile
    active = @nm.activate(profile, device: @veth)

    assert wait_for { active.state == :activated }, "connection was not activated"
    assert_equal [PROFILE, profile.uuid, :ethernet], [active.id, active.uuid, active.type]
    assert_equal [profile, [@veth]], [active.connection, active.devices]
    assert_equal [false, false, :none], [active.default?, active.vpn?, active.state_reason]
    assert_includes @nm.active_connections, active
    assert_equal active, @veth.active_connection
    assert wait_for { active.ip4_config }, "IPv4 config did not appear"
    assert_equal [ADDRESS], active.ip4_config.addresses
    assert_nil active.ip6_config

    @nm.deactivate(active)
    assert wait_for { active.state == :deactivated }, "connection was not deactivated"
    assert wait_for { !@nm.active_connections.include?(active) }, "object was not removed"
    assert_equal :deactivated, active.state
    assert_raises(NetworkManager::InvalidState) { active.deactivate }

    profile.delete
    assert_empty test_profiles
  end

  def test_activate_lets_network_manager_choose_the_device
    active = @nm.activate(add_profile)
    assert wait_for { active.state == :activated }, "connection was not activated"
    assert_equal [@veth], active.devices
    active.deactivate
    assert wait_for { active.state == :deactivated }, "connection was not deactivated"
  end

  def test_incompatible_or_unsuitable_devices_raise_activation_failed
    error = assert_raises(NetworkManager::ActivationFailed) { @nm.activate(add_profile, device: @nm.device(DUMMY)) }
    assert_match(/not compatible/, error.message)

    assert_raises(NetworkManager::ActivationFailed) { @nm.activate(add_profile(interface_name: "nmrb-missing0")) }
  end

  def test_deleted_profile_raises_not_found
    profile = add_profile
    profile.delete
    assert_raises(NetworkManager::NotFound) { @nm.activate(profile, device: @veth) }
  end
end
