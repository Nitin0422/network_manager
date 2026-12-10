# frozen_string_literal: true

require "test_helper"

class WirelessScanTest < Minitest::Test
  PATH = "/org/freedesktop/NetworkManager/Devices/3"
  DEVICE = "org.freedesktop.NetworkManager.Device"
  WIRELESS = "org.freedesktop.NetworkManager.Device.Wireless"
  PROPERTIES = "org.freedesktop.DBus.Properties"
  AP = "/org/freedesktop/NetworkManager/AccessPoint"

  def setup
    @bus = FakeBus.new
    @bus.add_object(PATH, DEVICE, "Interface" => "wlan0")
    @bus.add_object(PATH, WIRELESS, "AccessPoints" => ["#{AP}/1"], "ActiveAccessPoint" => "/")
    @device = NetworkManager::Device::Wireless.new(@bus, PATH)
    @requests = []
    @bus.on_method(PATH, WIRELESS, "RequestScan") do |options|
      @requests << options
      @on_scan&.call(@bus.opened_signals)
      []
    end
  end

  def finish_scan(signals)
    signals.emit(PATH, PROPERTIES, "PropertiesChanged", WIRELESS, {"LastScan" => 5}, [])
  end

  def test_access_points
    assert_equal [NetworkManager::AccessPoint.new(@bus, "#{AP}/1")], @device.access_points
    assert_nil @device.active_access_point
    @bus.change_silently(PATH, WIRELESS, "ActiveAccessPoint", "#{AP}/1")
    assert_equal NetworkManager::AccessPoint.new(@bus, "#{AP}/1"), @device.active_access_point
  end

  def test_request_scan
    assert_nil @device.request_scan
    assert_equal [{}], @requests
  end

  def test_request_scan_for_given_networks
    @device.request_scan(ssids: ["Home", "\xE9".b])
    variant = @requests.first.fetch("ssids")
    assert_equal ["aay", ["Home".bytes, [0xE9]]], [variant.member_type.to_s, variant.value]
  end

  def test_scan_returns_access_points_that_arrive_after_the_end_of_the_scan
    late = nil
    @on_scan = lambda do |signals|
      finish_scan(signals)
      late = Thread.new do
        sleep 0.05
        @bus.change_silently(PATH, WIRELESS, "AccessPoints", ["#{AP}/1", "#{AP}/2"])
        signals.emit(PATH, WIRELESS, "AccessPointAdded", "#{AP}/2")
      end
    end
    assert_equal ["#{AP}/1", "#{AP}/2"], @device.scan(ssids: ["Home"]).map(&:path)
    assert @requests.first.key?("ssids")
    assert_predicate @bus.opened_signals, :closed?
  ensure
    late&.join
  end

  def test_scan_ignores_outdated_cache
    @bus.property_cache.live = true
    @device.access_points # now cached
    @on_scan = lambda do |signals|
      @bus.change_silently(PATH, WIRELESS, "AccessPoints", ["#{AP}/2"])
      finish_scan(signals)
    end
    assert_equal ["#{AP}/2"], @device.scan.map(&:path)
  end

  def test_scan_returns_even_if_access_points_keep_changing
    stop = false
    chatter = nil
    @on_scan = lambda do |signals|
      finish_scan(signals)
      chatter = Thread.new do
        until stop
          signals.emit("#{AP}/1", PROPERTIES, "PropertiesChanged", "x", {"Strength" => 1}, [])
          sleep 0.02
        end
      rescue IOError
        nil # closed at the end of the scan
      end
    end
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    @device.scan
    assert_in_delta 1, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, 0.5
  ensure
    stop = true
    chatter&.join
  end

  def test_scan_timeout
    @on_scan = lambda do |signals|
      signals.emit(PATH, PROPERTIES, "PropertiesChanged", WIRELESS, {"Bitrate" => 5}, [])
      signals.emit("/other", PROPERTIES, "PropertiesChanged", WIRELESS, {"LastScan" => 5}, [])
    end
    error = assert_raises(NetworkManager::Timeout) { @device.scan(timeout: 0.1) }
    assert_equal "wlan0 did not finish scanning within 0.1 s", error.message
    assert_predicate @bus.opened_signals, :closed?
  end

  def test_scan_not_possible
    @bus.fail_method(PATH, WIRELESS, "RequestScan", "#{DEVICE}.NotAllowed")
    assert_raises(NetworkManager::InvalidState) { @device.scan }
    assert_predicate @bus.opened_signals, :closed?
  end
end
