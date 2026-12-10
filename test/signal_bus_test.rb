# frozen_string_literal: true

require "test_helper"

class SignalBusTest < Minitest::Test
  NM = "org.freedesktop.NetworkManager"
  DAEMON = "org.freedesktop.DBus"
  OWNER = ":1.5"

  # A message queue holding ready-made messages; also its own socket.
  class FakeQueue
    # Goes before Bus::RawCapture, which would parse bytes. ruby-dbus can't
    # marshal a message's sender (the bus daemon adds it), so bytes won't do.
    module Inbox
      def message_from_buffer_nonblock = inbox.shift
    end

    attr_reader :inbox
    attr_accessor :read_error

    def initialize
      @inbox = []
    end

    def buffer_from_socket_nonblock
      raise read_error if read_error
    end

    def socket = self

    def close = @closed = true

    def closed? = @closed
  end

  class FakeConnection
    attr_reader :message_queue, :calls
    attr_accessor :owner, :match_error

    def initialize(owner)
      @owner = owner
      @message_queue = FakeQueue.new
      @calls = []
    end

    def send_sync_or_async(message)
      @calls << [message.member, message.params.first.last]
      raise match_error if match_error
      return [] unless message.member == "GetNameOwner"
      raise DBus::Error.new("no owner", "org.freedesktop.DBus.Error.NameHasNoOwner") unless owner

      [owner]
    end
  end

  def setup
    @connection = FakeConnection.new(OWNER)
  end

  def connect
    @signals = NetworkManager::SignalBus.new(connection_factory: -> { @connection })
    @connection.message_queue.singleton_class.prepend(FakeQueue::Inbox)
  end

  def receive(member, *strings, sender: OWNER, interface: NM, type: DBus::Message::SIGNAL)
    message = DBus::Message.new(type)
    message.path = "/org/freedesktop/NetworkManager"
    message.interface = interface
    message.member = member
    message.sender = sender
    message.instance_variable_set(:@params, strings) # plain values, as after unmarshalling
    @connection.message_queue.inbox << message
  end

  def members
    @signals.read_events.map(&:member)
  end

  def test_subscribes_before_asking_for_the_owner
    connect
    assert_equal %w[AddMatch AddMatch GetNameOwner], @connection.calls.map(&:first)
  end

  def test_reads_all_available_events
    connect
    receive("First", "a", "b")
    receive("Second")
    first, second = @signals.read_events
    assert_equal ["/org/freedesktop/NetworkManager", NM, "First", %w[a b]], first.to_a
    assert_equal "Second", second.member
    assert_empty @signals.read_events
  end

  def test_ignores_signals_from_other_processes
    connect
    receive("Spoofed", sender: ":1.99")
    receive("NameOwnerChanged", NM, "", ":1.99", sender: ":1.99", interface: DAEMON)
    receive("Genuine")
    assert_equal %w[Genuine], members
  end

  def test_ignores_other_messages_from_the_bus_daemon
    connect
    receive("NameAcquired", ":1.7", sender: DAEMON, interface: DAEMON)
    receive("NameOwnerChanged", "org.example", "", ":1.8", sender: DAEMON, interface: DAEMON)
    assert_empty members
  end

  def test_follows_network_manager_restarts
    connect
    receive("NameOwnerChanged", NM, OWNER, "", sender: DAEMON, interface: DAEMON)
    receive("FromOldOwner")
    receive("NameOwnerChanged", NM, "", ":1.6", sender: DAEMON, interface: DAEMON)
    receive("FromNewOwner", sender: ":1.6")
    assert_equal %w[NameOwnerChanged NameOwnerChanged FromNewOwner], members
  end

  def test_connects_while_network_manager_is_not_running
    @connection.owner = nil
    connect
    receive("Anything")
    assert_empty members
  end

  def test_lost_connection_raises_daemon_unavailable
    connect
    [EOFError.new, Errno::ECONNRESET.new].each do |error|
      @connection.message_queue.read_error = error
      assert_raises(NetworkManager::DaemonUnavailable) { @signals.read_events }
    end
  end

  def test_failed_setup_closes_the_connection
    @connection.match_error = DBus::Error.new("limit", "org.freedesktop.DBus.Error.LimitsExceeded")
    assert_raises(NetworkManager::DBusError) { connect }
    assert_predicate @connection.message_queue, :closed?
  end

  def test_unreachable_bus_raises_daemon_unavailable
    assert_raises(NetworkManager::DaemonUnavailable) do
      NetworkManager::SignalBus.new(connection_factory: -> { raise Errno::ENOENT })
    end
  end
end
