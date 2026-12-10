# frozen_string_literal: true

module NetworkManager
  # Base class for proxies of NetworkManager D-Bus objects.
  #
  # Subclasses declare their interface and properties:
  #
  #   class Device < DBusObject
  #     dbus_interface "org.freedesktop.NetworkManager.Device"
  #     dbus_property :interface, "Interface"
  #     dbus_property(:ip4_config, "Ip4Config") { |path| IPConfig.new(bus, path) unless path == "/" }
  #   end
  #
  # Proxies are "live": every property read returns the current value, either
  # from D-Bus or, while an event loop keeps the cache current, from the
  # property cache. Two proxies for the same object path are equal.
  class DBusObject
    class << self
      # Sets (with an argument) or returns the D-Bus interface whose
      # properties and methods this class exposes. Inherited by subclasses.
      # @param name [String, nil]
      # @return [String, nil]
      def dbus_interface(name = nil)
        @dbus_interface = name if name
        @dbus_interface || (superclass.dbus_interface if superclass.respond_to?(:dbus_interface))
      end

      # Defines a reader method for a D-Bus property.
      #
      # @param method_name [Symbol] name of the Ruby reader
      # @param dbus_name [String] D-Bus property name
      # @param interface [String, nil] defaults to {dbus_interface}
      # @yieldparam value [Object] the raw D-Bus value; the block runs in the
      #   proxy's context and its result is returned instead
      # @return [Symbol]
      def dbus_property(method_name, dbus_name, interface: nil, &transform)
        own_properties[[interface, dbus_name]] = method_name
        define_method(method_name) do
          value = read_property(dbus_name, interface: interface || self.class.dbus_interface)
          transform ? instance_exec(value, &transform) : value
        end
      end

      # Defines an event for {DBusObject#on}, sent by NetworkManager as a D-Bus signal.
      #
      # @param name [Symbol] event name
      # @param member [String] D-Bus signal name
      # @param interface [String, nil] defaults to {dbus_interface}
      # @yieldparam params [Array] the raw D-Bus signal parameters; the block
      #   runs in the proxy's context and returns the Array of callback
      #   arguments, or nil to ignore the signal
      # @return [void]
      def dbus_event(name, member, interface: nil, &arguments)
        own_events[name] = [interface, member, arguments || ->(*) { [] }]
      end

      # Defines an event for changes of one property. The callback receives the
      # property's new value.
      #
      # @param name [Symbol] event name
      # @param dbus_name [String] D-Bus property name
      # @yieldparam value [Object] the raw D-Bus value; returns the callback argument
      # @return [void]
      def dbus_property_event(name, dbus_name, &transform)
        dbus_event(name, "PropertiesChanged", interface: Bus::PROPERTIES) do |interface, changed, _invalidated|
          next unless interface == dbus_interface && changed.key?(dbus_name)

          [instance_exec(changed[dbus_name], &transform)]
        end
      end

      # @return [Hash{Symbol => Array}] all events, including inherited ones
      # @api private
      def dbus_events
        inherited = superclass.respond_to?(:dbus_events) ? superclass.dbus_events : {}
        inherited.merge(own_events)
      end

      # D-Bus properties with a reader, including inherited ones.
      # @return [Hash{Array(String, String) => Symbol}] [interface, D-Bus name] => reader
      # @api private
      def dbus_properties
        inherited = superclass.respond_to?(:dbus_properties) ? superclass.dbus_properties : {}
        inherited.merge(own_properties.transform_keys { |(interface, name)| [interface || dbus_interface, name] })
      end

      private

      def own_events
        @own_events ||= {}
      end

      def own_properties
        @own_properties ||= {}
      end
    end

    dbus_event(:properties_changed, "PropertiesChanged", interface: Bus::PROPERTIES) do |interface, changed, invalidated|
      names = property_names(interface, changed.keys | invalidated)
      [names] unless names.empty?
    end

    # @return [Bus] the transport this proxy uses
    attr_reader :bus

    # @return [String] the D-Bus object path
    attr_reader :path

    # @param bus [Bus]
    # @param path [String]
    def initialize(bus, path)
      @bus = bus
      @path = path
    end

    # @return [String] the D-Bus interface of this proxy
    def dbus_interface
      self.class.dbus_interface
    end

    # All properties of an interface as a Hash of raw D-Bus values.
    # @param interface [String]
    # @return [Hash{String => Object}]
    def properties(interface: dbus_interface)
      bus.property_cache.fetch(path, interface) { bus.get_all_properties(path, interface) }
    end

    # Drops cached property values, so the next read goes to D-Bus.
    # @return [self]
    def refresh
      bus.property_cache.invalidate(path)
      self
    end

    # Calls the block when something happens to this object. Events are only
    # received while the event loop runs; see {Client#run} and
    # {Client#run_in_background}. The block runs on the loop's thread, so it
    # should be quick. It may use the API freely.
    #
    # Every object has the event +:properties_changed+, which passes the names
    # of the changed readers, e.g. +[:state, :active_connection]+. Each class
    # lists its other events in its description.
    #
    #   subscription = device.on(:state_changed) { |new, old, reason| ... }
    #   subscription.cancel
    #
    # @param event [Symbol]
    # @return [Subscription]
    # @raise [ArgumentError] unknown event, or no block given
    def on(event, &callback)
      raise ArgumentError, "a block is required" unless callback

      events = self.class.dbus_events
      interface, member, arguments = events.fetch(event) do
        raise ArgumentError, "unknown event #{event.inspect} for #{self.class.name}; " \
          "known events: #{events.keys.map(&:inspect).join(", ")}"
      end
      handler = bus.event_loop.subscribe(interface: interface || dbus_interface, member: member, path: path) do |signal|
        args = instance_exec(*signal.params, &arguments)
        callback.call(*args) if args
      end
      Subscription.new(bus.event_loop, handler)
    end

    # Proxies are equal when they are of the same class, use the same bus and
    # point to the same object path.
    def ==(other)
      other.instance_of?(self.class) && other.bus.equal?(bus) && other.path == path
    end
    alias_method :eql?, :==

    # @return [Integer] consistent with {#==}, so proxies work as Hash keys
    def hash
      [self.class, path].hash
    end

    # @return [String] e.g. "#<NetworkManager::Device /org/freedesktop/NetworkManager/Devices/3>"
    def inspect
      "#<#{self.class.name} #{path}>"
    end

    private

    # Reader names for changed properties. Properties without a reader get the
    # name a reader would have. Interfaces this class knows nothing about
    # (e.g. traffic statistics) give no names.
    def property_names(interface, dbus_names)
      readers = self.class.dbus_properties
      return [] unless interface == dbus_interface || readers.any? { |(known, _), _| known == interface }

      dbus_names.map do |name|
        readers.fetch([interface, name]) { name.gsub(/(?<=[a-z0-9])(?=[A-Z])/, "_").downcase.to_sym }
      end
    end

    def read_property(name, interface: dbus_interface)
      if bus.property_cache.live?
        props = properties(interface: interface)
        return props[name] if props.key?(name)
      end
      bus.get_property(path, interface, name)
    end

    def write_property(name, signature, value, interface: dbus_interface)
      bus.set_property(path, interface, name, signature, value)
      bus.property_cache.update(path, interface, {name => value})
      value
    end

    def call_method(member, signature = "", *args, interface: dbus_interface, exact: false)
      bus.call(path, interface, member, signature, *args, exact: exact)
    end
  end
end
