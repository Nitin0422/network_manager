# frozen_string_literal: true

require "integration_helper"

# T4: the D-Bus transport and base proxy against the real daemon.
class BusIntegrationTest < NetworkManager::IntegrationTest
  def setup
    super
    @client = NetworkManager.connect
  end

  def teardown
    @client&.close
    super
  end

  def test_connects_and_reads_supported_version
    assert_operator Gem::Version.new(@client.version), :>=, NetworkManager::Client::MINIMUM_VERSION
  end

  def test_get_all_properties_of_root_object
    props = @client.properties
    assert_equal @client.version, props["Version"]
    assert_kind_of Array, props["Devices"]
  end

  def test_method_call_with_explicit_signature
    path, = @client.bus.call(NetworkManager::Client::PATH, "org.freedesktop.NetworkManager",
      "GetDeviceByIpIface", "s", DUMMY)
    assert_match %r{\A/org/freedesktop/NetworkManager/Devices/\d+\z}, path
  end

  def test_unknown_device_raises_not_found
    error = assert_raises(NetworkManager::NotFound) do
      @client.bus.call(NetworkManager::Client::PATH, "org.freedesktop.NetworkManager",
        "GetDeviceByIpIface", "s", "nmrb-missing0")
    end
    assert_equal "org.freedesktop.NetworkManager.UnknownDevice", error.dbus_name
    refute_match(/caused by/, error.message)
  end

  def test_unknown_property_raises_invalid_arguments
    assert_raises(NetworkManager::InvalidArguments) do
      @client.bus.get_property(NetworkManager::Client::PATH, "org.freedesktop.NetworkManager", "NoSuchProperty")
    end
  end

  def test_concurrent_calls_from_threads
    versions = Array.new(8) { Thread.new { 20.times.map { @client.version } } }.flat_map(&:value)
    assert_equal [@client.version], versions.uniq
  end

  def test_separate_clients_use_separate_connections
    other = NetworkManager.connect
    refute_same @client.bus, other.bus
    assert_equal @client.version, other.version
  ensure
    other&.close
  end
end
