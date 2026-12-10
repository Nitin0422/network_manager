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
        define_method(method_name) do
          value = read_property(dbus_name, interface: interface || self.class.dbus_interface)
          transform ? instance_exec(value, &transform) : value
        end
      end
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
