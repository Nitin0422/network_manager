# frozen_string_literal: true

require "test_helper"

class ConnectionTest < Minitest::Test
  PATH = "/org/freedesktop/NetworkManager/Settings/4"
  IFACE = "org.freedesktop.NetworkManager.Settings.Connection"

  def setup
    @bus = FakeBus.new
    encoded = NetworkManager::SettingsCodec.encode(connection: {id: "office", uuid: "u-4", type: :ethernet})
    @bus.on_method(PATH, IFACE, "GetSettings") { [encoded] }
    @connection = NetworkManager::Connection.new(@bus, PATH)
  end

  def test_settings_are_decoded
    assert_equal({connection: {id: "office", uuid: "u-4", type: :ethernet}}, @connection.settings)
  end

  def test_id_and_uuid
    assert_equal "office", @connection.id
    assert_equal "u-4", @connection.uuid
  end
end
