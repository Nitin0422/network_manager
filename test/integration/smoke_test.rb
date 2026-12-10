# frozen_string_literal: true

require "integration_helper"

# Verifies the integration harness itself: daemon reachable, test devices
# managed, simulated access points visible, and profile cleanup working.
class SmokeTest < NetworkManager::IntegrationTest
  MIN_NM_VERSION = Gem::Version.new("1.30")

  def test_networkmanager_version_is_supported
    nm = system_bus[NM_SERVICE][NM_PATH][NM_SERVICE]
    assert_operator Gem::Version.new(nm["Version"]), :>=, MIN_NM_VERSION
  end

  def test_harness_devices_are_managed
    [DUMMY, VETH, WIFI_CLIENT].each do |dev|
      state = nmcli("-g", "GENERAL.STATE", "device", "show", dev).strip
      refute_match(/unmanaged/, state, "#{dev} should be managed by NetworkManager")
    end
  end

  def test_harness_devices_have_no_foreign_profiles
    [DUMMY, VETH, WIFI_CLIENT].each do |dev|
      bound = nmcli("-g", "NAME,DEVICE", "connection", "show").lines.map(&:strip)
        .select { |line| line.end_with?(":#{dev}") && !line.start_with?(PROFILE_PREFIX) }
      assert_empty bound, "#{dev} has a non-test profile active (NetworkManager auto-default?)"
    end
  end

  def test_simulated_access_points_are_visible
    down = %w[nmrb-ap0 nmrb-ap1 nmrb-ap2].reject { |ap| File.read("/sys/class/net/#{ap}/operstate").strip == "up" }
    assert_empty down, "simulated AP radios are down (this happens after a suspend); " \
      "re-run: sudo bin/teardown-integration && sudo bin/setup-integration"
    ssids = []
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
    loop do
      ssids = nmcli("-g", "SSID", "device", "wifi", "list", "ifname", WIFI_CLIENT, "--rescan", "yes")
        .lines.map(&:strip)
      break if (ACCESS_POINTS.values - ssids).empty?
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 1
    end
    assert_empty ACCESS_POINTS.values - ssids, "access points missing from scan (saw: #{ssids.inspect})"
  end

  def test_delete_test_profiles_removes_only_prefixed_profiles
    nmcli("connection", "add", "type", "ethernet", "ifname", DUMMY,
      "con-name", "#{PROFILE_PREFIX}smoke", "connection.autoconnect", "no")
    assert_includes test_profiles.map(&:last), "#{PROFILE_PREFIX}smoke"

    others_before = all_profile_uuids - test_profiles.map(&:first)
    delete_test_profiles!

    assert_empty test_profiles
    assert_equal others_before.sort, all_profile_uuids.sort, "non-test profiles must be untouched"
  end

  private

  def all_profile_uuids
    nmcli("-g", "UUID", "connection", "show").lines.map(&:strip)
  end
end
