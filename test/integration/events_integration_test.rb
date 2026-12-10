# frozen_string_literal: true

require "integration_helper"

# T12: changes made with nmcli arrive as events within 2 seconds.
class EventsIntegrationTest < NetworkManager::IntegrationTest
  PROFILE = "#{PROFILE_PREFIX}events"

  def setup
    super
    @nm = NetworkManager.connect
    @events = Queue.new
    @errors = []
    @nm.on_error { |error| @errors << error }
    @nm.run_in_background
  end

  def teardown
    dummy = @nm&.device(DUMMY)
    dummy.managed = true if dummy && !dummy.managed?
    @nm&.close
    super
  end

  def record(object, event)
    object.on(event) { |*args| @events << [event, *args] }
  end

  # Returns the first event for which the block is true.
  def await(timeout: 2)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    loop do
      event = @events.pop(timeout: [deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max)
      flunk "event did not arrive; errors: #{@errors.inspect}" unless event
      return event if yield event
    end
  end

  def gone?(device)
    device.interface
    false
  rescue NetworkManager::NotFound
    true
  end

  def add_profile
    nmcli("connection", "add", "save", "no", "type", "ethernet", "con-name", PROFILE, "ifname", VETH,
      "autoconnect", "no", "ipv4.method", "manual", "ipv4.addresses", "10.77.0.8/24", "ipv6.method", "disabled")
  end

  def test_profile_events
    record(@nm.settings, :connection_added)
    record(@nm.settings, :connection_removed)
    add_profile
    _, connection = await { |name, added| name == :connection_added && added.id == PROFILE }

    record(connection, :updated)
    nmcli("connection", "modify", "--temporary", PROFILE, "ipv4.dns", "9.9.9.9")
    await { |name, *| name == :updated }
    assert_equal ["9.9.9.9"], connection.settings[:ipv4][:dns]

    nmcli("connection", "delete", PROFILE)
    await { |name, removed| name == :connection_removed && removed == connection }
    assert_empty @errors
  end

  def test_device_state_events
    dummy = @nm.device(DUMMY)
    record(dummy, :state_changed)
    record(dummy, :properties_changed)
    nmcli("device", "set", DUMMY, "managed", "no")
    await { |name, new, old| [name, new, old] == %i[state_changed unmanaged disconnected] }
    await { |name, changed| name == :properties_changed && changed.include?(:managed?) }
    nmcli("device", "set", DUMMY, "managed", "yes")
    await { |name, new| [name, new] == %i[state_changed disconnected] }
    assert_empty @errors
  end

  # Activating a dummy profile makes NetworkManager create the device.
  def test_device_added_and_removed_events
    interface = "nmrb-dummy9"
    record(@nm, :device_added)
    record(@nm, :device_removed)
    nmcli("connection", "add", "save", "no", "type", "dummy", "con-name", PROFILE, "ifname", interface,
      "autoconnect", "no", "ipv4.method", "disabled", "ipv6.method", "disabled")
    nmcli("connection", "up", PROFILE)
    _, device = await { |name, added| name == :device_added && added.interface == interface }
    assert_instance_of NetworkManager::Device::Generic, device

    nmcli("connection", "delete", PROFILE)
    await { |name, removed| name == :device_removed && removed == device }
    # The object itself can outlive the event by a few milliseconds.
    assert wait_for(timeout: 2) { gone?(device) }, "removed device can still be read"
    assert_empty @errors
  end

  def test_active_connection_events
    add_profile
    active = nil
    veth = @nm.device(VETH)
    veth.on(:properties_changed) do |names|
      next unless names.include?(:active_connection) && veth.active_connection

      active = veth.active_connection
      record(active, :state_changed)
    end
    nmcli("connection", "up", PROFILE)
    await { |_, state| state == :activated }
    assert_equal PROFILE, active.id

    nmcli("connection", "down", PROFILE)
    assert_equal %i[state_changed deactivated user_disconnected], await { |_, state| state == :deactivated }
    assert_empty @errors
  end

  def test_cancelled_subscription_gets_nothing
    record(@nm.settings, :connection_added).cancel
    add_profile
    sleep 0.5
    assert_empty @events
  end
end
