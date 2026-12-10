# frozen_string_literal: true

require "test_helper"

class ActiveConnectionTest < Minitest::Test
  PATH = "/org/freedesktop/NetworkManager/ActiveConnection/7"
  IFACE = "org.freedesktop.NetworkManager.Connection.Active"

  def setup
    @bus = FakeBus.new.add_object(PATH, IFACE,
      "Id" => "office", "Uuid" => "u-1", "Type" => "802-3-ethernet", "State" => 2, "Default" => true)
    @active = NetworkManager::ActiveConnection.new(@bus, PATH)
  end

  def test_reads_properties
    assert_equal "office", @active.id
    assert_equal "u-1", @active.uuid
    assert_equal "802-3-ethernet", @active.type
    assert_equal :activated, @active.state
    assert_predicate @active, :default?
  end

  def test_unknown_state_is_returned_raw
    @bus.change_silently(PATH, IFACE, "State", 9)
    assert_equal 9, @active.state
  end
end
