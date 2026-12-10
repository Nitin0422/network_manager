# frozen_string_literal: true

require "test_helper"

class WifiTest < Minitest::Test
  NM = "org.freedesktop.NetworkManager"
  OPEN = {"Flags" => 0, "WpaFlags" => 0, "RsnFlags" => 0}.freeze
  WPA2 = {"Flags" => 1, "WpaFlags" => 0, "RsnFlags" => 0x188}.freeze

  def setup
    @bus = FakeBus.new
    @client = NetworkManager::Client.new(@bus)
    @bus.on_method(@client.path, NM, "GetDevices") { [%w[/dev/eth /dev/wifi1 /dev/wifi2]] }
    @bus.add_object("/dev/eth", "#{NM}.Device", "DeviceType" => 1)
    add_device("/dev/wifi1", [])
    add_device("/dev/wifi2", [])
  end

  def add_device(path, access_points)
    @bus.add_object(path, "#{NM}.Device", "DeviceType" => 2)
    @bus.add_object(path, "#{NM}.Device.Wireless", "AccessPoints" => access_points)
  end

  def add_access_point(path, ssid, strength, security = WPA2)
    @bus.add_object(path, "#{NM}.AccessPoint", {"Ssid" => ssid.bytes, "Strength" => strength}.merge(security))
  end

  def test_networks_are_grouped_by_ssid_and_sorted_by_strength
    add_device("/dev/wifi1", %w[/ap/1 /ap/2 /ap/3])
    add_device("/dev/wifi2", %w[/ap/4])
    add_access_point("/ap/1", "Home", 40, OPEN)
    add_access_point("/ap/2", "Cafe", 60, OPEN)
    add_access_point("/ap/3", "Home", 50)
    add_access_point("/ap/4", "Home", 90)

    home, cafe = networks = @client.wifi.networks
    assert_equal 2, networks.size
    assert_equal ["Home", 90, :wpa2, %w[/ap/4 /ap/3 /ap/1]], [home.ssid, home.strength, home.security, home.access_points.map(&:path)]
    assert_equal ["Cafe", 60, :open], [cafe.ssid, cafe.strength, cafe.security]
  end

  def test_hidden_and_vanished_access_points_are_left_out
    add_device("/dev/wifi1", %w[/ap/1 /ap/gone /ap/2])
    add_access_point("/ap/1", "", 90)
    add_access_point("/ap/2", "Home", 10)
    assert_equal ["Home"], @client.wifi.networks.map(&:ssid)
  end

  def test_no_networks
    assert_empty @client.wifi.networks
  end
end
