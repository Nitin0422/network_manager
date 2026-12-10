# frozen_string_literal: true

require "integration_helper"

# T11: the event loop against the real daemon.
class EventLoopIntegrationTest < NetworkManager::IntegrationTest
  PROFILE = "#{PROFILE_PREFIX}loop"
  SETTINGS_IFACE = "org.freedesktop.NetworkManager.Settings"

  def setup
    super
    @nm = NetworkManager.connect
    @errors = Queue.new
    @nm.on_error { |error| @errors << error }
  end

  def teardown
    @nm&.close
    super
  end

  def add_profile(id = PROFILE)
    @nm.settings.add(type: :ethernet, id: id, interface_name: VETH, persist: false,
      connection: {autoconnect: false}, ipv4: {addresses: ["10.77.0.7/24"]}, ipv6: {method: :disabled})
  end

  def count_calls(member)
    count = 0
    original = @nm.bus.method(:call)
    @nm.bus.define_singleton_method(:call) do |path, interface, name, *args, **opts|
      count += 1 if name == member
      original.call(path, interface, name, *args, **opts)
    end
    yield
    count
  end

  def test_concurrent_reads_while_the_loop_runs
    @nm.run_in_background
    threads = Array.new(50) do |n|
      # Cached property reads, and calls that always go to D-Bus.
      Thread.new { n.even? ? [@nm.version, @nm.device(VETH).interface] : [@nm.bus.get_property(@nm.path, @nm.dbus_interface, "Version"), VETH] }
    end
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
    threads.each { |thread| assert thread.join([deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max), "deadlock" }
    assert_equal [[@nm.version, VETH]], threads.map(&:value).uniq
    assert_equal true, @nm.stop
  end

  def test_no_event_is_missed_and_callbacks_can_use_the_api
    names = Queue.new
    @nm.bus.event_loop.subscribe(interface: SETTINGS_IFACE, member: "NewConnection") do |event|
      names << NetworkManager::Connection.new(@nm.bus, event.params.first).id
    end
    @nm.run_in_background
    expected = Array.new(10) { |n| "#{PROFILE}-#{n}" }
    reader = Thread.new { 200.times { @nm.permissions } }
    expected.each { |id| add_profile(id) }

    assert_equal expected, Array.new(10) { names.pop(timeout: 5) }
    assert reader.join(30), "deadlock"
    assert_empty @errors
  end

  def test_cached_properties_follow_changes
    profile = add_profile
    veth = @nm.device(VETH)
    @nm.run_in_background
    assert_equal :disconnected, veth.state

    reads = count_calls("GetAll") do
      active = @nm.activate(profile, device: veth)
      assert wait_for { veth.state == :activated && active.ip4_config }, "cached state was not updated"
      assert_equal active, veth.active_connection
      assert_cache_matches_daemon(veth, active, profile, @nm)

      veth.disconnect
      assert wait_for { veth.state == :disconnected && active.state == :deactivated }, "cached state was not updated"
      assert_nil veth.active_connection
      assert wait_for { !@nm.active_connections.include?(active) }
      assert_raises(NetworkManager::NotFound) { active.id }
    end
    assert_operator reads, :<, 15, "properties should come from the cache"
  ensure
    veth.autoconnect = true if veth && !veth.autoconnect? # Disconnect turns it off
  end

  def test_run_returns_when_stopped_from_a_callback
    @nm.bus.event_loop.subscribe(interface: SETTINGS_IFACE, member: "NewConnection") { @nm.stop }
    thread = Thread.new { @nm.run }
    assert wait_for { @nm.running? }
    add_profile
    assert thread.join(5), "run did not return"
  end

  private

  # Catches properties that NetworkManager changes without sending a signal.
  def assert_cache_matches_daemon(*objects)
    objects.each do |object|
      same = wait_for(timeout: 3) { object.properties == @nm.bus.get_all_properties(object.path, object.dbus_interface) }
      actual = @nm.bus.get_all_properties(object.path, object.dbus_interface)
      assert same, "#{object.inspect}: stale #{actual.reject { |key, value| object.properties[key] == value }.keys}"
    end
  end
end
