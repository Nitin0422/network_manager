# frozen_string_literal: true

require "integration_helper"

# T15: joining the simulated access points. Every call names the simulated
# device, so real Wi-Fi is never touched. Addresses are static because the
# access points have no DHCP server. Profiles are named after the SSID, which
# starts with PROFILE_PREFIX, so they are cleaned up.
class WifiConnectIntegrationTest < NetworkManager::IntegrationTest
  ADDRESS = "10.77.0.12/24"
  OPTIONS = {connection: {autoconnect: false}, ipv4: {addresses: [ADDRESS]}, ipv6: {method: :disabled}}.freeze

  def setup
    super
    @nm = NetworkManager.connect
    @wlan = @nm.device(WIFI_CLIENT)
    assert wait_for { @wlan.state == :disconnected }, "device is still busy"
  end

  def teardown
    if @wlan
      @nm.wifi.disconnect(device: @wlan)
      @wlan.autoconnect = true unless @wlan.autoconnect? # Disconnect turns it off
    end
    @nm&.close
    super
  end

  def connect(network, password: nil, **options)
    @nm.wifi.connect(ACCESS_POINTS.fetch(network), password: password, device: @wlan, **OPTIONS, **options)
  end

  def assert_connected(active, network)
    assert_equal :activated, active.state
    assert_equal [ADDRESS], active.ip4_config.addresses
    assert_equal ACCESS_POINTS.fetch(network), @wlan.active_access_point.ssid
  end

  def test_join_and_leave_an_open_network
    assert_connected connect(:open), :open
    @nm.wifi.disconnect(device: @wlan)
    assert wait_for { @wlan.state == :disconnected }
    @nm.wifi.disconnect(device: @wlan) # does nothing
  end

  def test_join_wpa2_and_reuse_the_profile
    assert_connected connect(:wpa2, password: WIFI_PASSWORD), :wpa2
    assert_equal 1, test_profiles.size
    @nm.wifi.disconnect(device: @wlan)
    assert wait_for { @wlan.state == :disconnected }

    assert_connected @nm.wifi.connect(ACCESS_POINTS[:wpa2], device: @wlan), :wpa2
    assert_equal 1, test_profiles.size
  end

  def test_join_wpa3
    assert_connected connect(:wpa3, password: WIFI_PASSWORD), :wpa3
  end

  def test_join_while_the_event_loop_runs
    @nm.run_in_background
    assert_connected connect(:wpa2, password: WIFI_PASSWORD), :wpa2
  end

  def test_wrong_wpa2_password_leaves_nothing_behind
    error = assert_raises(NetworkManager::ActivationFailed) { connect(:wpa2, password: "wrong-password") }
    assert_equal :no_secrets, error.reason
    assert_empty test_profiles
    assert wait_for { @wlan.state == :disconnected }
  end

  def test_wrong_wpa3_password_leaves_nothing_behind
    error = assert_raises(NetworkManager::ActivationFailed) { connect(:wpa3, password: "wrong-password") }
    assert_equal :no_secrets, error.reason
    assert_empty test_profiles
  end

  def test_wrong_password_does_not_damage_a_saved_profile
    profile = @nm.settings.add(type: :wifi, id: "#{PROFILE_PREFIX}saved", ssid: ACCESS_POINTS[:wpa2],
      password: WIFI_PASSWORD, interface_name: WIFI_CLIENT, persist: false, **OPTIONS)
    assert_raises(NetworkManager::ActivationFailed) { connect(:wpa2, password: "wrong-password") }

    assert_equal [profile.uuid], test_profiles.map(&:first)
    assert_equal WIFI_PASSWORD, profile.secrets(:wifi_security)[:psk].reveal
    assert wait_for { @wlan.state == :disconnected }
    assert_connected connect(:wpa2), :wpa2
  end

  def test_unknown_network
    assert_raises(NetworkManager::NotFound) do
      @nm.wifi.connect("#{PROFILE_PREFIX}missing", device: @wlan)
    end
    assert_empty test_profiles
  end

  def test_invalid_password
    assert_raises(NetworkManager::InvalidSettings) { connect(:wpa2, password: "short") }
    assert_empty test_profiles
  end
end
