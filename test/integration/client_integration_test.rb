# frozen_string_literal: true

require "integration_helper"

# T6: daemon state, global switches and permissions against the real daemon.
class ClientIntegrationTest < NetworkManager::IntegrationTest
  def setup
    super
    @nm = NetworkManager.connect
  end

  def teardown
    @nm&.close
    super
  end

  def test_state_and_connectivity_are_known_symbols
    assert_includes NetworkManager::Enums::STATE.values, @nm.state
    assert_includes NetworkManager::Enums::CONNECTIVITY.values, @nm.connectivity
    assert_includes NetworkManager::Enums::CONNECTIVITY.values, @nm.check_connectivity
  end

  def test_flags_match_nmcli
    assert_equal nmcli("-g", "NETWORKING", "general", "status").strip == "enabled", @nm.networking_enabled?
    assert_equal nmcli("-g", "WIFI", "radio").strip == "enabled", @nm.wireless_enabled?
    assert_equal nmcli("-g", "WIFI-HW", "radio").strip == "enabled", @nm.wireless_hardware_enabled?
  end

  def test_active_connections_match_nmcli
    expected = nmcli("-g", "UUID", "connection", "show", "--active").lines.map(&:strip).sort
    assert_equal expected, @nm.active_connections.map(&:uuid).sort
    @nm.active_connections.each { |ac| assert_includes NetworkManager::Enums::ACTIVE_CONNECTION_STATE.values, ac.state }
  end

  def test_primary_connection_is_active_or_nil
    primary = @nm.primary_connection
    skip "no primary connection on this machine" unless primary
    assert_includes @nm.active_connections, primary
    assert_predicate primary, :default?
  end

  def test_permissions_match_nmcli
    expected = nmcli("-g", "PERMISSION,VALUE", "general", "permissions").lines.to_h do |line|
      action, value = line.strip.split(":", 2)
      [action, value.to_sym]
    end
    assert_equal expected, @nm.permissions
    assert @nm.permitted?(:enable_disable_wifi), "harness polkit rule should allow Wi-Fi toggling"
  end

  def test_setting_current_values_changes_nothing
    networking = @nm.networking_enabled?
    wifi = @nm.wireless_enabled?
    @nm.networking_enabled = networking
    @nm.wireless_enabled = wifi
    assert_equal [networking, wifi], [@nm.networking_enabled?, @nm.wireless_enabled?]
  end

  def test_toggle_wifi_radio
    destructive!
    original = @nm.wireless_enabled?
    begin
      @nm.wireless_enabled = !original
      assert wait_for { @nm.wireless_enabled? == !original }, "Wi-Fi radio did not switch"
      assert_equal ((!original) ? "enabled" : "disabled"), nmcli("-g", "WIFI", "radio").strip
    ensure
      @nm.wireless_enabled = original
    end
    assert wait_for { @nm.wireless_enabled? == original }, "Wi-Fi radio was not restored"
  end

  def test_toggle_networking
    destructive!
    skip "networking is disabled; refusing to touch it" unless @nm.networking_enabled?
    begin
      @nm.networking_enabled = false
      assert wait_for { !@nm.networking_enabled? && @nm.state == :asleep }, "networking did not turn off"
    ensure
      @nm.networking_enabled = true
    end
    assert wait_for { @nm.networking_enabled? }, "networking was not restored"
  end

  private

  def wait_for(timeout: 10)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    until yield
      return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.2
    end
    true
  end
end
