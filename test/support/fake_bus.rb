# frozen_string_literal: true

# In-memory stand-in for NetworkManager::Bus, for unit tests. Implements the
# same interface (call, get_property, get_all_properties, set_property,
# name_has_owner?, property_cache, close) and records every call.
class FakeBus
  SERVICE = NetworkManager::Bus::SERVICE

  attr_reader :property_cache, :event_loop, :signals, :calls

  def initialize(owners: [SERVICE])
    @objects = Hash.new { |h, path| h[path] = {} }
    @methods = {}
    @owners = owners
    @calls = []
    @property_cache = NetworkManager::PropertyCache.new
    @signals = FakeSignalBus.new
    @event_loop = NetworkManager::EventLoop.new(@property_cache, connect: -> { @signals.open })
    @closed = false
  end

  # Registers properties for an object path and interface.
  def add_object(path, interface, properties = {})
    @objects[path][interface] = properties.dup
    self
  end

  # Registers a method implementation: the block receives the call's args and
  # returns the out parameters as an Array.
  def on_method(path, interface, member, &impl)
    @methods[[path, interface, member]] = impl
    self
  end

  # Makes a method fail with a D-Bus error, translated the way Bus translates it.
  def fail_method(path, interface, member, dbus_name, message = "simulated failure")
    on_method(path, interface, member) { raise NetworkManager::Errors.for_name(dbus_name, message) }
  end

  def call(path, interface, member, signature = "", *args, destination: SERVICE, exact: false)
    record(:call, path, interface, member, signature, *args)
    impl = @methods[[path, interface, member]] or
      raise NetworkManager::Errors.for_name("org.freedesktop.DBus.Error.UnknownMethod", "No such method #{member}")
    impl.call(*args)
  end

  def get_property(path, interface, name)
    record(:get, path, interface, name)
    props = interface_properties(path, interface)
    props.fetch(name) do
      raise NetworkManager::Errors.for_name("org.freedesktop.DBus.Error.InvalidArgs", "No such property “#{name}”")
    end
  end

  def get_all_properties(path, interface)
    record(:get_all, path, interface)
    interface_properties(path, interface).dup
  end

  def set_property(path, interface, name, signature, value)
    record(:set, path, interface, name, signature, value)
    interface_properties(path, interface)[name] = value
    nil
  end

  # Opens a connection of its own, e.g. for waiting; #signals is the event loop's.
  # #before_wait runs when it opens, to emit events that arrive during a wait.
  attr_accessor :before_wait

  def open_signals
    FakeSignalBus.new.open.tap do |signals|
      @opened_signals = signals
      before_wait&.call(signals)
    end
  end

  attr_reader :opened_signals

  def name_has_owner?(name)
    @owners.include?(name)
  end

  def close
    @closed = true
  end

  def closed?
    @closed
  end

  # Simulates a PropertiesChanged signal arriving through the event loop.
  def emit_properties_changed(path, interface, changed, invalidated = [])
    interface_properties(path, interface).merge!(changed)
    property_cache.update(path, interface, changed, invalidated)
  end

  # Changes a value on the "daemon" side without a signal (e.g. a missed update).
  def change_silently(path, interface, name, value)
    interface_properties(path, interface)[name] = value
  end

  def calls_of(kind)
    calls.select { |c| c.first == kind }
  end

  private

  def record(*entry)
    @calls << entry
  end

  def interface_properties(path, interface)
    unless @objects.key?(path) && @objects[path].key?(interface)
      raise NetworkManager::Errors.for_name("org.freedesktop.DBus.Error.UnknownMethod",
        "Object does not exist at path “#{path}”")
    end
    @objects[path][interface]
  end
end
