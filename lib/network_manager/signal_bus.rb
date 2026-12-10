# frozen_string_literal: true

module NetworkManager
  # The D-Bus connection that receives NetworkManager's signals. It belongs to
  # one {EventLoop} run and is never used for API calls; see
  # docs/decisions/0001-threading.md.
  #
  # It subscribes to every signal NetworkManager sends. There are few of them,
  # the property cache needs most of them anyway, and it means subscriptions
  # never have to touch this connection while the loop is reading from it.
  #
  # @api private
  class SignalBus
    # A received signal. +params+ are plain Ruby values.
    Event = Struct.new(:path, :interface, :member, :params)

    OWNER_CHANGED = "NameOwnerChanged"
    RULES = [
      "type='signal',sender='#{Bus::DBUS_SERVICE}',interface='#{Bus::DBUS_SERVICE}'," \
        "member='#{OWNER_CHANGED}',arg0='#{Bus::SERVICE}'",
      "type='signal',sender='#{Bus::SERVICE}'"
    ].freeze

    # Connects and subscribes. Signals sent after this returns are received.
    # @param connection_factory [#call] returns a connected ruby-dbus BusConnection
    # @raise [DaemonUnavailable] if the system bus cannot be reached
    def initialize(connection_factory: -> { DBus::ASystemBus.new })
      @bus = Bus.new(connection_factory: -> { @connection = connection_factory.call })
      RULES.each { |rule| call_daemon("AddMatch", rule) }
      @owner = current_owner
    rescue Error
      close
      raise
    end

    # @return [IO] becomes readable when signals may have arrived
    def io
      @connection.message_queue.socket
    end

    # Reads what has arrived, without blocking.
    # @return [Array<Event>]
    # @raise [DaemonUnavailable] the connection to the bus was lost
    def read_events
      queue = @connection.message_queue
      queue.buffer_from_socket_nonblock
      events = []
      while (message = queue.message_from_buffer_nonblock)
        events << Event.new(message.path, message.interface, message.member, message.params) if accept?(message)
      end
      events
    rescue IOError, SystemCallError => e
      raise DaemonUnavailable, "lost connection to the system bus: #{e.message}"
    end

    # @return [void]
    def close
      @bus&.close
    end

    private

    # Any process may send a signal straight to this connection, so match rules
    # alone don't prove that it came from NetworkManager.
    def accept?(message)
      return false unless message.message_type == DBus::Message::SIGNAL

      if message.sender == Bus::DBUS_SERVICE
        return false unless message.member == OWNER_CHANGED && message.params.first == Bus::SERVICE

        new_owner = message.params.last
        @owner = new_owner.empty? ? nil : new_owner
        true
      else
        !@owner.nil? && message.sender == @owner
      end
    end

    def current_owner
      call_daemon("GetNameOwner", Bus::SERVICE).first
    rescue DaemonUnavailable => e
      raise unless e.dbus_name # nil: the bus itself is gone

      nil # NetworkManager is not running at the moment
    end

    def call_daemon(member, argument)
      @bus.call(Bus::DBUS_PATH, Bus::DBUS_SERVICE, member, "s", argument, destination: Bus::DBUS_SERVICE)
    end
  end
end
