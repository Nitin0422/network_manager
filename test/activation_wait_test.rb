# frozen_string_literal: true

require "test_helper"

class ActivationWaitTest < Minitest::Test
  NM = "org.freedesktop.NetworkManager"
  ACTIVE = "#{NM}.Connection.Active"
  DEVICE = "#{NM}.Device"
  ACTIVATING, ACTIVATED, DEACTIVATING, DEACTIVATED = 1, 2, 3, 4

  def setup
    @bus = FakeBus.new
    @bus.add_object("/active/1", ACTIVE, "Id" => "office", "State" => ACTIVATING, "Devices" => ["/dev/1"],
      "Connection" => "/settings/1", "Ip4Config" => "/ip4", "Ip6Config" => "/")
    publish_addresses
    stub_profile(ipv4: :manual, ipv6: :disabled)
    @active = NetworkManager::ActiveConnection.new(@bus, "/active/1")
  end

  def stub_profile(methods)
    data = NetworkManager::SettingsCodec.encode(methods.transform_values { |method| {method: method} })
    @bus.on_method("/settings/1", "#{NM}.Settings.Connection", "GetSettings") { [data] }
  end

  def publish_addresses(addresses = [{"address" => "10.0.0.5", "prefix" => 24}])
    @bus.add_object("/ip4", "#{NM}.IP4Config", "AddressData" => addresses)
  end

  # Emits events as soon as the wait starts: [:active, state, reason] or
  # [:device, state, reason].
  def script(*events)
    @bus.before_wait = lambda do |signals|
      events.each do |kind, state, reason, path|
        (kind == :active) ? signals.emit(path || "/active/1", ACTIVE, "StateChanged", state, reason) : signals.emit(path || "/dev/1", DEVICE, "StateChanged", state, 0, reason)
      end
    end
  end

  def wait(timeout: 1)
    @active.wait_until_activated(timeout: timeout)
  end

  def failure_reason
    assert_raises(NetworkManager::ActivationFailed) { wait }.reason
  end

  def elapsed
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end

  def test_returns_self_once_activated
    script([:active, ACTIVATING, 0], [:active, ACTIVATED, 0])
    assert_same @active, wait
    assert_predicate @bus.opened_signals, :closed?
  end

  def test_already_activated
    @bus.change_silently("/active/1", ACTIVE, "State", ACTIVATED)
    assert_same @active, wait
  end

  def test_events_of_other_connections_are_ignored
    script([:active, DEACTIVATED, 2, "/active/9"], [:device, 120, 7, "/dev/9"], [:active, ACTIVATED, 0])
    assert_same @active, wait
  end

  def test_failure_reports_the_reason_of_the_device
    script([:device, 60, 0], [:device, 120, 7], [:active, DEACTIVATED, 3], [:device, 30, 0])
    error = assert_raises(NetworkManager::ActivationFailed) { wait }
    assert_equal :no_secrets, error.reason
    assert_equal "\"office\" could not be activated: no_secrets", error.message
    assert_predicate @bus.opened_signals, :closed?
  end

  def test_failure_reports_a_specific_reason_of_the_connection
    script([:device, 110, 39], [:active, DEACTIVATING, 0], [:active, DEACTIVATED, 10])
    assert_equal :login_failed, failure_reason
  end

  def test_rejected_secrets
    script([:device, 60, 0], [:device, 50, 0], [:device, 60, 8])
    error = assert_raises(NetworkManager::ActivationFailed) do
      NetworkManager::ActivationWaiter.open(@bus) { |waiter| waiter.wait(@active, timeout: 1, fail_on_rejected_secrets: true) }
    end
    assert_equal :no_secrets, error.reason
    assert_raises(NetworkManager::Timeout) { wait(timeout: 0.1) }
  end

  def test_first_request_for_secrets_is_no_failure
    script([:device, 60, 0], [:device, 40, 0], [:active, ACTIVATED, 0])
    NetworkManager::ActivationWaiter.open(@bus) do |waiter|
      assert_same @active, waiter.wait(@active, timeout: 1, fail_on_rejected_secrets: true)
    end
  end

  def test_failure_without_a_device_reason
    script([:active, DEACTIVATED, 3])
    assert_equal :device_disconnected, failure_reason
  end

  def test_connection_that_failed_before_the_wait_has_no_reason
    gone = NetworkManager::ActiveConnection.new(@bus, "/active/gone")
    error = assert_raises(NetworkManager::ActivationFailed) { gone.wait_until_activated }
    assert_nil error.reason
    assert_match(/unknown reason/, error.message)
  end

  def test_timeout
    script([:device, 60, 0])
    error = nil
    assert_in_delta 0.1, elapsed { error = assert_raises(NetworkManager::Timeout) { wait(timeout: 0.1) } }, 0.1
    assert_equal "\"office\" was not activated within 0.1 s (device state: need_auth)", error.message
    assert_predicate @bus.opened_signals, :closed?
  end

  def test_no_timeout
    script([:active, ACTIVATED, 0])
    assert_same @active, wait(timeout: nil)
  end

  def test_network_manager_quits
    @bus.before_wait = lambda do |signals|
      signals.emit("/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged", NM, ":1.5", "")
    end
    assert_raises(NetworkManager::DaemonUnavailable) { wait }
  end

  def test_waits_for_the_ip_config
    publish_addresses([])
    script([:active, ACTIVATED, 0])
    publisher = Thread.new do
      Thread.pass until @bus.opened_signals
      sleep 0.1
      publish_addresses
      @bus.opened_signals.emit("/ip4", "org.freedesktop.DBus.Properties", "PropertiesChanged", "#{NM}.IP4Config", {}, [])
    end
    assert_operator elapsed { wait }, :>=, 0.1
    assert_equal ["10.0.0.5/24"], @active.ip4_config.addresses
  ensure
    publisher&.join
  end

  def test_missing_ip_config_is_no_failure
    publish_addresses([])
    script([:active, ACTIVATED, 0])
    assert_in_delta 0.2, elapsed { assert_same @active, wait(timeout: 0.2) }, 0.1
  end

  def test_does_not_wait_for_addresses_that_are_not_configured
    publish_addresses([])
    stub_profile(ipv4: :disabled, ipv6: :ignore)
    script([:active, ACTIVATED, 0])
    assert_operator elapsed { wait }, :<, 0.1
  end

  def test_one_automatic_family_is_enough
    stub_profile(ipv4: :auto, ipv6: :auto)
    script([:active, ACTIVATED, 0])
    assert_operator elapsed { wait }, :<, 0.1
  end

  def test_failure_while_waiting_for_the_ip_config
    publish_addresses([])
    script([:active, ACTIVATED, 0], [:device, 120, 5], [:active, DEACTIVATED, 3])
    assert_equal :ip_config_unavailable, failure_reason
  end

  def test_drops_outdated_cached_values
    @bus.property_cache.live = true
    assert_equal :activating, @active.state # now cached
    script([:active, ACTIVATED, 0])
    @bus.change_silently("/active/1", ACTIVE, "State", ACTIVATED)
    wait
    assert_equal :activated, @active.state
  end

  def test_activate_with_wait_sees_a_failure_that_happens_at_once
    client = NetworkManager::Client.new(@bus)
    profile = NetworkManager::Connection.new(@bus, "/settings/1")
    @bus.on_method(client.path, NM, "ActivateConnection") do
      @bus.opened_signals.emit("/dev/1", DEVICE, "StateChanged", 120, 40, 7)
      @bus.opened_signals.emit("/active/1", ACTIVE, "StateChanged", DEACTIVATED, 3)
      @bus.change_silently("/active/1", ACTIVE, "State", DEACTIVATED)
      ["/active/1"]
    end
    error = assert_raises(NetworkManager::ActivationFailed) { client.activate(profile, wait: true) }
    assert_equal :no_secrets, error.reason
  end

  def test_activate_does_not_wait_by_default
    client = NetworkManager::Client.new(@bus)
    @bus.on_method(client.path, NM, "ActivateConnection") { ["/active/1"] }
    assert_equal @active, client.activate(NetworkManager::Connection.new(@bus, "/settings/1"))
    assert_nil @bus.opened_signals
  end
end
