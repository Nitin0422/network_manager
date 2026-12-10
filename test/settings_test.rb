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

  def test_hostname
    @bus.add_object(PATH, IFACE, "Hostname" => "laptop")
    assert_equal "laptop", @settings.hostname
    @bus.add_object(PATH, IFACE, "Hostname" => "")
    assert_nil @settings.hostname
  end
end
