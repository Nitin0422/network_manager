# frozen_string_literal: true

require "test_helper"

class BusTest < Minitest::Test
  # Records messages and replies with canned params or raises a canned error.
  class FakeConnection
    attr_reader :messages
    attr_accessor :reply, :error

    def initialize
      @messages = []
      @reply = []
    end

    def send_sync_or_async(message)
      @messages << message
      raise error if error
      reply
    end

    # Exact mode: yields a received-style reply carrying raw bytes.
    attr_accessor :exact_reply

    def send_sync(message)
      @messages << message
      yield exact_reply
    end
  end

  # Builds a reply as it would arrive on a Bus connection: marshalled bytes,
  # read back through RawCapture.
  def received(signature, *values)
    reply = DBus::Message.new(DBus::Message::METHOD_RETURN)
    reply.reply_serial = 1
    reply.sender = ":1.1"
    DBus::Type::Parser.new(signature).parse.zip(values).each { |t, v| reply.add_param(t, v) }
    queue = Object.new
    queue.instance_variable_set(:@buffer, reply.marshall)
    queue.singleton_class.prepend(NetworkManager::Bus::RawCapture)
    queue.singleton_class.define_method(:message_from_buffer_nonblock) { nil } # replaced by RawCapture
    queue.message_from_buffer_nonblock
  end

  # Params of an outgoing ruby-dbus message are [type, value] pairs.
  def values(message)
    message.params.map(&:last)
  end

  def setup
    @conn = FakeConnection.new
    @bus = NetworkManager::Bus.new(connection_factory: -> { @conn })
  end

  def test_call_builds_message_with_explicit_signature
    @conn.reply = ["/org/freedesktop/NetworkManager/Devices/3"]
    result = @bus.call("/org/freedesktop/NetworkManager", "org.freedesktop.NetworkManager",
      "GetDeviceByIpIface", "s", "eth0")

    message = @conn.messages.last
    assert_equal "/org/freedesktop/NetworkManager", message.path
    assert_equal "org.freedesktop.NetworkManager", message.interface
    assert_equal "GetDeviceByIpIface", message.member
    assert_equal "org.freedesktop.NetworkManager", message.destination
    assert_equal "s", message.signature
    assert_equal ["eth0"], values(message)
    assert_equal ["/org/freedesktop/NetworkManager/Devices/3"], result
  end

  def test_call_rejects_argument_count_mismatch
    assert_raises(ArgumentError) { @bus.call("/", "i", "M", "ss", "only-one") }
  end

  def test_get_property_returns_single_value
    @conn.reply = ["1.46.0"]
    assert_equal "1.46.0", @bus.get_property("/p", "org.example.I", "Version")
    message = @conn.messages.last
    assert_equal ["org.freedesktop.DBus.Properties", "Get", "ss"], [message.interface, message.member, message.signature]
    assert_equal ["org.example.I", "Version"], values(message)
  end

  def test_get_all_properties_returns_hash
    @conn.reply = [{"Version" => "1.46.0"}]
    assert_equal({"Version" => "1.46.0"}, @bus.get_all_properties("/p", "org.example.I"))
    assert_equal "GetAll", @conn.messages.last.member
  end

  def test_set_property_sends_typed_variant
    @bus.set_property("/p", "org.example.I", "WirelessEnabled", "b", false)
    message = @conn.messages.last
    assert_equal ["Set", "ssv"], [message.member, message.signature]
    variant = values(message).last
    assert_equal "b", variant.member_type.to_s
    assert_equal false, variant.value
  end

  def test_name_has_owner_asks_the_bus_daemon
    @conn.reply = [true]
    assert @bus.name_has_owner?("org.freedesktop.NetworkManager")
    message = @conn.messages.last
    assert_equal ["org.freedesktop.DBus", "/org/freedesktop/DBus", "NameHasOwner"],
      [message.destination, message.path, message.member]
  end

  def test_translates_dbus_errors
    @conn.error = DBus::Error.new("No device found for the requested iface.; caused by 3 sender=:1.14",
      "org.freedesktop.NetworkManager.UnknownDevice")
    error = assert_raises(NetworkManager::NotFound) { @bus.call("/", "i", "M") }
    assert_equal "No device found for the requested iface.", error.message
    assert_equal "org.freedesktop.NetworkManager.UnknownDevice", error.dbus_name
  end

  def test_lost_connection_raises_daemon_unavailable
    @conn.error = EOFError.new("end of file")
    assert_raises(NetworkManager::DaemonUnavailable) { @bus.call("/", "i", "M") }
  end

  def test_unreachable_system_bus_raises_daemon_unavailable
    error = assert_raises(NetworkManager::DaemonUnavailable) do
      NetworkManager::Bus.new(connection_factory: -> { raise Errno::ENOENT, "/run/dbus/system_bus_socket" })
    end
    assert_match(/system bus/, error.message)
  end

  def test_raw_capture_keeps_bytes_and_consumes_buffer
    message = received("u", 7)
    assert_instance_of DBus::Message, message
    assert_equal [7], message.params
    refute_nil message.instance_variable_get(:@nmrb_raw)
  end

  def test_exact_params_keep_dbus_types
    message = received("a{sv}", {"n" => DBus::Data::Variant.new(5, member_type: "t")})
    params = NetworkManager::Bus.exact_params(message)
    entry = params.first.exact_value.first.exact_value
    assert_equal "n", entry.first.value
    assert_equal "t", entry.last.member_type.to_s
  end

  def test_exact_params_need_raw_bytes
    assert_raises(NetworkManager::Error) { NetworkManager::Bus.exact_params(DBus::Message.new) }
  end

  def test_exact_call_returns_typed_params
    @conn.exact_reply = received("t", 9)
    params = @bus.call("/p", "org.example.I", "M", exact: true)
    assert_instance_of DBus::Data::UInt64, params.first
    assert_equal 9, params.first.value
  end

  def test_exact_call_translates_errors
    @conn.exact_reply = DBus::Error.new("denied", "org.freedesktop.NetworkManager.PermissionDenied")
    assert_raises(NetworkManager::PermissionDenied) { @bus.call("/p", "org.example.I", "M", exact: true) }
  end

  def test_has_its_own_property_cache
    assert_instance_of NetworkManager::PropertyCache, @bus.property_cache
  end
end
