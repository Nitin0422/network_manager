# frozen_string_literal: true

require "test_helper"

class AccessPointTest < Minitest::Test
  PATH = "/org/freedesktop/NetworkManager/AccessPoint/7"
  IFACE = "org.freedesktop.NetworkManager.AccessPoint"

  def access_point(properties = {})
    @bus = FakeBus.new.add_object(PATH, IFACE, {"Flags" => 0, "WpaFlags" => 0, "RsnFlags" => 0}.merge(properties))
    NetworkManager::AccessPoint.new(@bus, PATH)
  end

  def test_properties
    ap = access_point("HwAddress" => "02:00:00:00:02:00", "Strength" => 72, "Frequency" => 2437,
      "MaxBitrate" => 54000, "Mode" => 2)
    assert_equal ["02:00:00:00:02:00", 72, 2437, 54000, :infrastructure],
      [ap.bssid, ap.strength, ap.frequency, ap.max_bitrate, ap.mode]
  end

  def test_utf8_ssid
    ssid = access_point("Ssid" => "Café ☕".bytes).ssid
    assert_equal ["Café ☕", Encoding::UTF_8], [ssid, ssid.encoding]
  end

  def test_non_utf8_ssid_keeps_its_bytes
    bytes = "Café".encode(Encoding::ISO_8859_1).bytes
    ssid = access_point("Ssid" => bytes).ssid
    assert_equal [bytes, Encoding::BINARY], [ssid.bytes, ssid.encoding]
  end

  def test_hidden_ssid_is_nil
    assert_nil access_point("Ssid" => []).ssid
  end

  def test_band
    {
      2412 => :"2.4ghz", 2484 => :"2.4ghz", 5180 => :"5ghz", 5885 => :"5ghz",
      5955 => :"6ghz", 7115 => :"6ghz", 58320 => nil
    }.each do |frequency, band|
      actual = access_point("Frequency" => frequency).band
      band ? assert_equal(band, actual, frequency) : assert_nil(actual)
    end
  end

  # [Flags, WpaFlags, RsnFlags] => security. 0x88 is pairwise and group CCMP.
  def test_security
    {
      [0, 0, 0] => :open,
      [0x2, 0, 0] => :open, # WPS
      [0, 0, 0x1000] => :open, # announces a separate OWE network
      [0, 0, 0x888] => :owe,
      [1, 0, 0] => :wep,
      [1, 0x144, 0] => :wpa,
      [1, 0x144, 0x188] => :wpa2,
      [1, 0, 0x188] => :wpa2, # nmrb-test-wpa2
      [1, 0, 0x488] => :wpa3, # nmrb-test-wpa3
      [1, 0, 0x588] => :wpa2_wpa3,
      [1, 0, 0x288] => :enterprise,
      [1, 0x244, 0] => :enterprise,
      [1, 0, 0x2000] => :enterprise
    }.each do |(flags, wpa, rsn), security|
      actual = access_point("Flags" => flags, "WpaFlags" => wpa, "RsnFlags" => rsn).security
      assert_equal security, actual, format("%#x %#x %#x", flags, wpa, rsn)
    end
  end
end
