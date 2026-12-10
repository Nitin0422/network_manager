# frozen_string_literal: true

require "integration_helper"

# T14: scanning with the simulated radio. It can't see real networks.
class WifiScanIntegrationTest < NetworkManager::IntegrationTest
  EXPECTED = {
    ACCESS_POINTS[:open] => [:open, 2412],
    ACCESS_POINTS[:wpa2] => [:wpa2, 2437],
    ACCESS_POINTS[:wpa3] => [:wpa3, 2462]
  }.freeze

  def setup
    super
    @nm = NetworkManager.connect
    @wlan = @nm.device(WIFI_CLIENT)
  end

  def teardown
    @nm&.close
    super
  end

  def test_scan_finds_the_test_networks
    found = @wlan.scan(timeout: 30)
    assert_equal EXPECTED, found.to_h { |ap| [ap.ssid, [ap.security, ap.frequency]] }
    found.each do |ap|
      assert_equal [:"2.4ghz", :infrastructure], [ap.band, ap.mode]
      assert_includes 1..100, ap.strength
      assert_match(/\A(\h\h:){5}\h\h\z/, ap.bssid)
    end
    assert_nil @wlan.active_access_point
  end

  def test_scan_while_the_event_loop_runs
    @nm.run_in_background
    @wlan.access_points # cached
    assert_equal EXPECTED.keys.sort, @wlan.scan(ssids: [ACCESS_POINTS[:wpa2]], timeout: 30).map(&:ssid).sort
  end

  def test_networks_include_the_test_networks
    @wlan.scan(timeout: 30)
    networks = @nm.wifi.networks.to_h { |network| [network.ssid, network.security] }
    EXPECTED.each { |ssid, (security, _)| assert_equal security, networks[ssid] }
  end
end
