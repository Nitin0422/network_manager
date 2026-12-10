# frozen_string_literal: true

require "test_helper"
require "open3"

module NetworkManager
  # Names and helpers shared by the integration suite. The devices and access
  # points are created by bin/setup-integration; see docs/TESTING.md.
  module IntegrationHarness
    NM_SERVICE = "org.freedesktop.NetworkManager"
    NM_PATH = "/org/freedesktop/NetworkManager"

    # Every connection profile a test creates must use this prefix so it is
    # cleaned up automatically.
    PROFILE_PREFIX = "nmrb-test-"

    DUMMY = "nmrb-dummy0"
    VETH = "nmrb-veth0"
    VETH_PEER = "nmrb-veth1"
    WIFI_CLIENT = "nmrb-wlan0"
    WIFI_PASSWORD = "nmrb-test-pass"
    ACCESS_POINTS = {
      open: "nmrb-test-open",
      wpa2: "nmrb-test-wpa2",
      wpa3: "nmrb-test-wpa3"
    }.freeze

    module_function

    def system_bus
      DBus::SystemBus.instance
    end

    def nm_available?
      system_bus.proxy.ListNames.first.include?(NM_SERVICE)
    rescue DBus::Error, SystemCallError
      false
    end

    def harness_ready?
      [DUMMY, VETH, WIFI_CLIENT].all? { |dev| File.exist?("/sys/class/net/#{dev}") }
    end

    def destructive_enabled?
      ENV["NM_DESTRUCTIVE"] == "1"
    end

    # Runs nmcli and returns stdout; raises with stderr if it fails.
    def nmcli(*args)
      out, err, status = Open3.capture3("nmcli", *args)
      raise "nmcli #{args.join(" ")} failed: #{err.strip}" unless status.success?
      out
    end

    # [[uuid, name], ...] for every profile whose name starts with PROFILE_PREFIX.
    def test_profiles
      nmcli("-g", "UUID,NAME", "connection", "show").each_line.filter_map do |line|
        uuid, name = line.chomp.split(":", 2)
        name = name.to_s.gsub("\\:", ":")
        [uuid, name] if name.start_with?(PROFILE_PREFIX)
      end
    end

    def delete_test_profiles!
      test_profiles.each { |uuid, _| nmcli("connection", "delete", "uuid", uuid) }
    end
  end

  # Base class for tests that talk to the real NetworkManager daemon.
  #
  # - Skips when NetworkManager or the harness devices are missing.
  # - Deletes every "nmrb-test-*" profile after each test.
  # - Call #destructive! first in tests that change global state (networking or
  #   Wi-Fi radio on/off); they only run with NM_DESTRUCTIVE=1 and must restore
  #   the original state themselves.
  class IntegrationTest < Minitest::Test
    include IntegrationHarness

    def setup
      super
      skip "NetworkManager is not running on the system bus" unless nm_available?
      skip "integration harness not set up: run `sudo bin/setup-integration` (see docs/TESTING.md)" unless harness_ready?
    end

    def teardown
      delete_test_profiles! if nm_available?
    ensure
      super
    end

    def destructive!
      skip "changes global network state: set NM_DESTRUCTIVE=1 to run" unless destructive_enabled?
    end

    # Polls the block until it returns a truthy value; false on timeout.
    def wait_for(timeout: 10)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      until yield
        return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        sleep 0.2
      end
      true
    end
  end
end
