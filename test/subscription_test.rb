# frozen_string_literal: true

require "test_helper"

# The events of every class, and the objects returned by #on.
class SubscriptionTest < Minitest::Test
  NM = "org.freedesktop.NetworkManager"
  PROPERTIES = "org.freedesktop.DBus.Properties"

  def setup
    @bus = FakeBus.new
    @received = Queue.new
    @errors = Queue.new
    @bus.event_loop.on_error { |error| @errors << error }
    @bus.event_loop.run_in_background
  end

  def teardown
    @bus.event_loop.stop
  end

  def listen(object, event)
    object.on(event) { |*args| @received << args }
  end

  def emit(object, member, *params, interface: object.dbus_interface)
    @bus.signals.emit(object.path, interface, member, *params)
  end

  def change(object, changed, invalidated = [], interface: object.dbus_interface)
    emit(object, "PropertiesChanged", interface, changed, invalidated, interface: PROPERTIES)
  end

  def receive
    @received.pop(timeout: 2) or flunk "nothing received; errors: #{Array.new(@errors.size) { @errors.pop }.inspect}"
  end

  # Waits until everything emitted so far has been handled.
  def sync
    done = Queue.new
    marker = @bus.event_loop.subscribe(interface: "test", member: "Sync") { done << true }
    @bus.signals.emit("/", "test", "Sync")
    done.pop(timeout: 2) or flunk "event loop is stuck"
    @bus.event_loop.unsubscribe(marker)
  end

  def client = NetworkManager::Client.new(@bus)

  def settings = NetworkManager::Settings.new(@bus)

  def wired(path = "/dev/1") = NetworkManager::Device::Wired.new(@bus, path)

  def test_client_state_changed
    listen(client, :state_changed)
    emit(client, "StateChanged", 70)
    assert_equal [:connected_global], receive
  end

  def test_client_connectivity_changed
    listen(client, :connectivity_changed)
    change(client, {"State" => 70})
    change(client, {"Connectivity" => 1}, interface: "org.example")
    change(client, {"Connectivity" => 2})
    assert_equal [:portal], receive
    sync
    assert_empty @received
  end

  def test_client_device_added
    @bus.add_object("/dev/1", "#{NM}.Device", "DeviceType" => 1)
    listen(client, :device_added)
    emit(client, "DeviceAdded", "/dev/1")
    device, = receive
    assert_instance_of NetworkManager::Device::Wired, device
    assert_equal "/dev/1", device.path
  end

  def test_client_device_added_and_gone_again_is_ignored
    listen(client, :device_added)
    emit(client, "DeviceAdded", "/dev/gone")
    sync
    assert_empty @received
    assert_empty @errors
  end

  def test_client_device_removed_equals_the_known_device
    names = {wired => "eth0"}
    listen(client, :device_removed)
    emit(client, "DeviceRemoved", "/dev/1")
    device, = receive
    assert_equal wired, device
    assert_equal "eth0", names[device]
    refute_equal wired("/dev/2"), device
  end

  def test_device_state_changed
    listen(wired, :state_changed)
    emit(wired("/dev/2"), "StateChanged", 30, 100, 0)
    emit(wired, "StateChanged", 120, 60, 7)
    assert_equal %i[failed need_auth no_secrets], receive
  end

  def test_settings_connection_added_and_removed
    listen(settings, :connection_added)
    listen(settings, :connection_removed)
    emit(settings, "NewConnection", "/settings/1")
    emit(settings, "ConnectionRemoved", "/settings/2")
    assert_equal [NetworkManager::Connection.new(@bus, "/settings/1")], receive
    assert_equal [NetworkManager::Connection.new(@bus, "/settings/2")], receive
  end

  def test_connection_updated
    connection = NetworkManager::Connection.new(@bus, "/settings/1")
    listen(connection, :updated)
    emit(connection, "Updated")
    assert_equal [], receive
  end

  def test_active_connection_state_changed
    active = NetworkManager::ActiveConnection.new(@bus, "/active/1")
    listen(active, :state_changed)
    emit(active, "StateChanged", 4, 9)
    emit(active, "StateChanged", 2, 99)
    assert_equal %i[deactivated no_secrets], receive
    assert_equal [:activated, 99], receive, "unknown values are passed as they are"
  end

  def test_properties_changed_passes_reader_names
    listen(wired, :properties_changed)
    change(wired, {"State" => 30, "DeviceType" => 1, "Managed" => true, "Ip4Config" => "/"}, ["Metered"])
    assert_equal [%i[state type managed? ip4_config metered]], receive

    change(wired, {"Speed" => 100}, interface: NetworkManager::Device::Wired::WIRED)
    assert_equal [%i[speed]], receive
  end

  def test_properties_changed_ignores_unrelated_interfaces
    listen(wired, :properties_changed)
    change(wired, {"TxBytes" => 1}, interface: "#{NM}.Device.Statistics")
    sync
    assert_empty @received
  end

  def test_properties_are_current_in_the_callback
    @bus.add_object("/dev/1", "#{NM}.Device", "State" => 100)
    device = wired
    assert_equal :activated, device.state # now cached
    device.on(:state_changed) { @received << [device.state] }
    @bus.change_silently("/dev/1", "#{NM}.Device", "State", 30)
    emit(device, "StateChanged", 30, 100, 0) # sent before PropertiesChanged
    assert_equal [:disconnected], receive
  end

  def test_every_class_has_properties_changed
    [client, settings, wired, NetworkManager::Connection.new(@bus, "/c"), NetworkManager::ActiveConnection.new(@bus, "/a"),
      NetworkManager::IPConfig::IPv4.new(@bus, "/ip")].each do |object|
      assert_instance_of NetworkManager::Subscription, object.on(:properties_changed) {}
    end
  end

  def test_unknown_event
    error = assert_raises(ArgumentError) { client.on(:device_addded) {} }
    assert_match(/unknown event :device_addded for NetworkManager::Client/, error.message)
    assert_match(/:device_added/, error.message)
    assert_raises(ArgumentError) { settings.on(:state_changed) {} }
  end

  def test_block_is_required
    assert_raises(ArgumentError) { client.on(:state_changed) }
  end

  def test_cancel
    subscription = listen(client, :state_changed)
    assert_predicate subscription, :active?
    2.times { subscription.cancel }
    refute_predicate subscription, :active?
    emit(client, "StateChanged", 70)
    sync
    assert_empty @received
  end

  def test_cancel_from_the_callback
    subscription = client.on(:state_changed) do |state|
      @received << [state]
      subscription.cancel
    end
    2.times { emit(client, "StateChanged", 70) }
    sync
    assert_equal 1, @received.size
  end
end
