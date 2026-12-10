# frozen_string_literal: true

require "test_helper"

class SettingsTest < Minitest::Test
  PATH = NetworkManager::Settings::PATH
  IFACE = "org.freedesktop.NetworkManager.Settings"
  CONNECTION_IFACE = "org.freedesktop.NetworkManager.Settings.Connection"
  UNKNOWN_OBJECT = "org.freedesktop.DBus.Error.UnknownObject"

  def setup
    @bus = FakeBus.new
    @settings = NetworkManager::Settings.new(@bus)
    @bus.on_method(PATH, IFACE, "ListConnections") { [[profile(1), profile(2), profile(3)]] }
    add_profile(1, "home")
    add_profile(2, "office")
    add_profile(3, "office")
  end

  def profile(number)
    "#{PATH}/#{number}"
  end

  def add_profile(number, id)
    encoded = NetworkManager::SettingsCodec.encode(connection: {id: id, uuid: "u-#{number}", type: :ethernet})
    @bus.on_method(profile(number), CONNECTION_IFACE, "GetSettings") { [encoded] }
  end

  def test_connections
    assert_equal [1, 2, 3].map { |n| NetworkManager::Connection.new(@bus, profile(n)) }, @settings.connections
  end

  def test_find_by_uuid
    requested = nil
    @bus.on_method(PATH, IFACE, "GetConnectionByUuid") do |uuid|
      requested = uuid
      [profile(2)]
    end
    assert_equal NetworkManager::Connection.new(@bus, profile(2)), @settings.find(uuid: "u-2")
    assert_equal "u-2", requested
  end

  def test_find_by_unknown_uuid_returns_nil
    @bus.fail_method(PATH, IFACE, "GetConnectionByUuid", "#{IFACE}.InvalidConnection")
    assert_nil @settings.find(uuid: "nope")
  end

  def test_find_by_uuid_raises_other_errors
    @bus.fail_method(PATH, IFACE, "GetConnectionByUuid", "#{IFACE}.PermissionDenied")
    assert_raises(NetworkManager::PermissionDenied) { @settings.find(uuid: "u-2") }
  end

  def test_find_by_id_returns_the_first_match
    assert_equal profile(2), @settings.find(id: "office").path
    assert_nil @settings.find(id: "cafe")
  end

  def test_find_by_id_skips_profiles_deleted_meanwhile
    @bus.fail_method(profile(1), CONNECTION_IFACE, "GetSettings", UNKNOWN_OBJECT)
    assert_equal profile(2), @settings.find(id: "office").path
  end

  def test_find_needs_exactly_one_criterion
    assert_raises(ArgumentError) { @settings.find }
    assert_raises(ArgumentError) { @settings.find(uuid: "u-1", id: "home") }
  end

  def capture_add
    @bus.on_method(PATH, IFACE, "AddConnection2") do |settings, flags, args|
      @added = {settings: NetworkManager::SettingsCodec.decode(settings), flags: flags, args: args}
      [profile(9), {}]
    end
  end

  def test_add_returns_the_new_connection
    capture_add
    connection = @settings.add(type: :ethernet, id: "lab", interface_name: "eth0")

    assert_equal NetworkManager::Connection.new(@bus, profile(9)), connection
    assert_equal "lab", @added[:settings][:connection][:id]
    assert_equal "eth0", @added[:settings][:connection][:interface_name]
    assert_equal({}, @added[:args])
  end

  def test_add_saves_to_disk_unless_persist_is_false
    capture_add
    @settings.add(type: :ethernet, id: "lab")
    assert_equal 0x1, @added[:flags]
    @settings.add(type: :ethernet, id: "lab", persist: false)
    assert_equal 0x2, @added[:flags]
  end

  def test_add_reports_invalid_settings
    message = "ipv4.method: method 'manual' requires at least an address or a route"
    @bus.fail_method(PATH, IFACE, "AddConnection2", "#{CONNECTION_IFACE}.MissingProperty", message)
    error = assert_raises(NetworkManager::InvalidSettings) do
      @settings.add(type: :ethernet, id: "lab", ipv4: {method: :manual})
    end
    assert_equal message, error.message
  end

  def test_hostname
    @bus.add_object(PATH, IFACE, "Hostname" => "laptop")
    assert_equal "laptop", @settings.hostname
    @bus.add_object(PATH, IFACE, "Hostname" => "")
    assert_nil @settings.hostname
  end
end
