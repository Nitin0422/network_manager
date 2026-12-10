# frozen_string_literal: true

require "test_helper"
require "timeout"

class EventLoopTest < Minitest::Test
  PATH = "/org/freedesktop/NetworkManager/Devices/1"
  IFACE = "org.freedesktop.NetworkManager.Device"
  PROPERTIES = "org.freedesktop.DBus.Properties"

  def setup
    @source = FakeSignalBus.new
    @cache = NetworkManager::PropertyCache.new
    @loop = NetworkManager::EventLoop.new(@cache, connect: -> { @source.open })
    @received = Queue.new
    @errors = Queue.new
    @loop.on_error { |error| @errors << error }
  end

  def teardown
    @loop.stop
  end

  def subscribe(member = "Ping", path: nil, &block)
    @loop.subscribe(interface: IFACE, member: member, path: path, &block || ->(event) { @received << event.params })
  end

  def emit(*params, member: "Ping", path: PATH, interface: IFACE)
    @source.emit(path, interface, member, *params)
  end

  def receive(queue = @received)
    queue.pop(timeout: 2) or flunk "nothing received"
  end

  # Waits until everything emitted so far has been handled.
  def sync
    done = Queue.new
    handler = subscribe("Sync") { done << true }
    emit(member: "Sync")
    receive(done)
    @loop.unsubscribe(handler)
  end

  def test_background_loop_delivers_events_in_order
    subscribe
    @loop.run_in_background
    3.times { |n| emit(n) }
    assert_equal [[0], [1], [2]], Array.new(3) { receive }
  end

  def test_callbacks_run_on_one_background_thread
    subscribe { @received << Thread.current }
    @loop.run_in_background
    2.times { emit }
    threads = Array.new(2) { receive }
    assert_equal 1, threads.uniq.size
    refute_equal Thread.current, threads.first
  end

  def test_handlers_only_get_matching_events
    subscribe(path: PATH)
    @loop.run_in_background
    emit(1, path: "/other")
    emit(2, member: "Other")
    emit(3, interface: "org.example")
    emit(4)
    assert_equal [4], receive
    assert_empty @received
  end

  def test_unsubscribe
    handler = subscribe
    @loop.run_in_background
    @loop.unsubscribe(handler)
    emit
    sync
    assert_empty @received
  end

  def test_a_callback_can_unsubscribe_another_one_for_the_same_event
    second = nil
    subscribe { @loop.unsubscribe(second) }
    second = subscribe
    @loop.run_in_background
    emit
    sync
    assert_empty @received
  end

  def test_subscribing_while_running
    @loop.run_in_background
    subscribe
    emit(1)
    assert_equal [1], receive
  end

  def test_failing_callback_is_reported_and_the_loop_continues
    subscribe { raise "boom" }
    subscribe
    @loop.run_in_background
    2.times { |n| emit(n) }
    assert_equal [[0], [1]], Array.new(2) { receive }, "other handlers and later events still work"
    assert_equal "boom", receive(@errors).message
    assert_predicate @loop, :running?
  end

  def test_errors_go_to_stderr_by_default
    @loop = NetworkManager::EventLoop.new(@cache, connect: -> { @source.open })
    _, err = capture_io do
      subscribe { raise "boom" }
      @loop.run_in_background
      emit
      sync
    end
    assert_match(/network_manager: .*boom/, err)
  end

  def test_failing_error_handler_does_not_end_the_loop
    @loop.on_error { raise "handler failed" }
    _, err = capture_io do
      subscribe { raise "boom" }
      @loop.run_in_background
      emit
      sync
    end
    assert_match(/handler failed/, err)
    assert_match(/boom/, err)
    assert_predicate @loop, :running?
  end

  def test_stop_ends_the_thread_and_closes_the_connection
    @loop.run_in_background
    subscribe { @received << Thread.current }
    emit
    thread = receive
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_equal true, @loop.stop
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1
    refute_predicate thread, :alive?
    assert_predicate @source, :closed?
    refute_predicate @loop, :running?
  end

  def test_stop_when_not_running
    assert_equal true, @loop.stop
  end

  def test_stop_from_a_callback_ends_a_blocking_run
    results = []
    subscribe { results << @loop.stop }
    subscribe { results << :second_handler }
    thread = Thread.new { @loop.run }
    Thread.pass until @loop.running?
    2.times { emit }
    assert thread.join(2), "run did not return"
    assert_equal [false, :second_handler], results, "events after stop are not delivered"
  end

  def test_stop_from_a_trap_handler
    previous = trap("USR1") { @loop.stop }
    subscribe { Process.kill("USR1", Process.pid) }
    feeder = Thread.new do
      Thread.pass until @loop.running?
      emit
    end
    Timeout.timeout(5) { @loop.run }
    refute_predicate @loop, :running?
  ensure
    feeder&.join
    trap("USR1", previous || "DEFAULT")
  end

  def test_stop_gives_up_waiting_for_a_stuck_callback
    release = Queue.new
    subscribe do
      @received << true
      release.pop
    end
    @loop.run_in_background
    emit
    receive
    assert_equal false, @loop.stop
    assert_raises(NetworkManager::InvalidState) { @loop.run_in_background }
    release << true
    assert_equal true, @loop.stop
  end

  def test_running_twice_is_rejected
    @loop.run_in_background
    assert_raises(NetworkManager::InvalidState) { @loop.run }
    assert_raises(NetworkManager::InvalidState) { @loop.run_in_background }
    assert_equal 1, @source.opened
  end

  def test_can_run_again_and_keeps_subscriptions
    subscribe
    2.times do |n|
      @loop.run_in_background
      emit(n)
      assert_equal [n], receive
      @loop.stop
    end
  end

  def test_failure_to_connect_is_raised_to_the_caller
    failing = NetworkManager::EventLoop.new(@cache, connect: -> { raise NetworkManager::DaemonUnavailable })
    assert_raises(NetworkManager::DaemonUnavailable) { failing.run_in_background }
    refute_predicate failing, :running?
    refute_predicate @cache, :live?
  end

  def test_lost_connection_is_raised_by_run
    thread = Thread.new { assert_raises(NetworkManager::DaemonUnavailable) { @loop.run } }
    Thread.pass until @loop.running?
    @source.disconnect
    assert thread.join(2)
    refute_predicate @loop, :running?
    refute_predicate @cache, :live?
  end

  def test_lost_connection_in_background_is_reported
    @loop.run_in_background
    @source.disconnect
    assert_instance_of NetworkManager::DaemonUnavailable, receive(@errors)
    refute_predicate @loop, :running?
  end

  # --- property cache ---

  def cached(path = PATH)
    @cache.fetch(path, IFACE) { {"State" => :loaded} }["State"]
  end

  def test_cache_is_live_only_while_running
    refute_predicate @cache, :live?
    @loop.run_in_background
    assert_predicate @cache, :live?
    @loop.stop
    refute_predicate @cache, :live?
  end

  def test_property_changes_update_the_cache
    @loop.run_in_background
    cached
    emit(IFACE, {"State" => 30}, [], interface: PROPERTIES, member: "PropertiesChanged")
    sync
    assert_equal 30, cached
  end

  def test_removed_objects_and_restarts_drop_cached_values
    @loop.run_in_background
    [
      [PATH, [], {interface: "org.freedesktop.DBus.ObjectManager", member: "InterfacesRemoved", path: "/org/freedesktop"}],
      ["org.freedesktop.NetworkManager", ":1.1", "", {interface: "org.freedesktop.DBus", member: "NameOwnerChanged"}]
    ].each do |*params, target|
      cached
      @cache.update(PATH, IFACE, {"State" => :stale})
      emit(*params, **target)
      sync
      assert_equal :loaded, cached
    end
  end

  def test_reads_bypass_the_cache_while_a_callback_runs
    subscribe { @received << @cache.live? }
    @loop.run_in_background
    emit
    assert_equal [false], [@received.pop(timeout: 2)]
    @loop.stop
  end
end
