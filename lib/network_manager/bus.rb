# frozen_string_literal: true

require "dbus"

module NetworkManager
  # The gem's D-Bus transport for method calls and property access.
  #
  # Owns one dedicated system-bus connection (never ruby-dbus's shared
  # +SystemBus.instance+). Calls from any number of threads are serialised in
  # arrival order. Signals are received on a separate connection owned by the
  # event loop, as described in docs/decisions/0001-threading.md.
  #
  # Messages are built with explicit D-Bus signatures, so no introspection
  # round-trips are needed and argument types are exact.
  #
  # @api private
  class Bus
    # Keeps the raw bytes of each received message, so replies can be decoded
    # again in ruby-dbus's :exact mode (values keep their D-Bus types). Prepended
    # to the singleton class of the gem's own connections' message queues only.
    # Mirrors ruby-dbus 0.25 MessageQueue#message_from_buffer_nonblock.
    module RawCapture
      def message_from_buffer_nonblock
        return nil if @buffer.empty?

        message, size = DBus::Message.new.unmarshall_buffer(@buffer)
        message.instance_variable_set(:@nmrb_raw, @buffer.slice!(0, size))
        message
      rescue DBus::IncompleteBufferException
        nil
      end
    end

    SERVICE = "org.freedesktop.NetworkManager"
    PROPERTIES = "org.freedesktop.DBus.Properties"
    DBUS_SERVICE = "org.freedesktop.DBus"
    DBUS_PATH = "/org/freedesktop/DBus"

    # @return [PropertyCache]
    attr_reader :property_cache

    # @return [EventLoop] receives signals on its own connection when run
    attr_reader :event_loop

    # @param connection_factory [#call] returns a connected ruby-dbus BusConnection
    # @raise [DaemonUnavailable] if the system bus cannot be reached
    def initialize(connection_factory: -> { DBus::ASystemBus.new })
      @connection = connect(connection_factory)
      @connection.message_queue.singleton_class.prepend(RawCapture) if @connection.respond_to?(:message_queue)
      @lock = FairLock.new
      @property_cache = PropertyCache.new
      @event_loop = EventLoop.new(@property_cache, connect: method(:open_signals))
    end

    # Calls a D-Bus method and returns its out parameters.
    #
    # @param path [String] object path
    # @param interface [String]
    # @param member [String] method name
    # @param signature [String] D-Bus signature of +args+, e.g. "ss"
    # @param args [Array] arguments matching +signature+
    # @param destination [String] bus name of the peer
    # @param exact [Boolean] return out parameters as ruby-dbus +Data+ objects
    #   that keep their exact D-Bus types (needed for lossless settings)
    # @return [Array] the method's out parameters
    # @raise [NetworkManager::Error] translated D-Bus errors
    def call(path, interface, member, signature = "", *args, destination: SERVICE, exact: false)
      message = build_message(path, interface, member, signature, args, destination)
      return @lock.synchronize { @connection.send_sync_or_async(message) } unless exact

      reply = nil
      @lock.synchronize { @connection.send_sync(message) { |r| reply = r } }
      raise reply if reply.is_a?(DBus::Error)

      self.class.exact_params(reply)
    rescue DBus::Error => e
      raise Errors.translate(e)
    rescue EOFError, SystemCallError => e
      raise DaemonUnavailable, "lost connection to the system bus: #{e.message}"
    end

    # @return [Object] the value of one property
    def get_property(path, interface, name)
      call(path, PROPERTIES, "Get", "ss", interface, name).first
    end

    # @return [Hash{String => Object}] all properties of +interface+ on +path+
    def get_all_properties(path, interface)
      call(path, PROPERTIES, "GetAll", "s", interface).first
    end

    # @param signature [String] D-Bus type of +value+, e.g. "b"
    def set_property(path, interface, name, signature, value)
      call(path, PROPERTIES, "Set", "ssv", interface, name, DBus::Data::Variant.new(value, member_type: signature))
      nil
    end

    # @param name [String] a bus name
    # @return [Boolean] whether a process currently owns +name+
    def name_has_owner?(name)
      call(DBUS_PATH, DBUS_SERVICE, "NameHasOwner", "s", name, destination: DBUS_SERVICE).first
    end

    # Opens another connection, which receives NetworkManager's signals. The
    # caller has to close it.
    # @return [SignalBus]
    # @raise [DaemonUnavailable]
    def open_signals
      SignalBus.new
    end

    # Closes the connection. The bus can't be used afterwards.
    def close
      @connection.message_queue.socket.close
    rescue IOError, SystemCallError, NoMethodError
      nil
    end

    # Decodes a received message's body again, keeping exact D-Bus types.
    # @param message [DBus::Message] received on a connection with {RawCapture}
    # @return [Array<DBus::Data::Base>]
    def self.exact_params(message)
      raw = message.instance_variable_get(:@nmrb_raw) or
        raise Error, "raw bytes of the reply are unavailable; exact decoding needs a Bus-owned connection"
      return [] if message.signature.to_s.empty?

      unmarshaller = DBus::PacketUnmarshaller.new(raw, DBus::RawMessage.endianness(raw[0]))
      unmarshaller.unmarshall(DBus::Message::MESSAGE_SIGNATURE)
      unmarshaller.align_body
      unmarshaller.unmarshall(message.signature, mode: :exact)
    end

    private

    def connect(factory)
      factory.call
    rescue SystemCallError, IOError, DBus::Error, DBus::Connection::NameRequestError => e
      raise DaemonUnavailable, "cannot connect to the D-Bus system bus: #{e.message}"
    end

    def build_message(path, interface, member, signature, args, destination)
      types = DBus::Type::Parser.new(signature).parse
      unless types.size == args.size
        raise ArgumentError, "signature #{signature.inspect} expects #{types.size} arguments, got #{args.size}"
      end

      DBus::Message.new(DBus::Message::METHOD_CALL).tap do |m|
        m.path = path
        m.interface = interface
        m.member = member
        m.destination = destination
        types.zip(args).each { |type, arg| m.add_param(type, arg) }
      end
    end
  end
end
