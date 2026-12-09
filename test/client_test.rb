# frozen_string_literal: true

require "test_helper"

class ClientTest < Minitest::Test
  PATH = NetworkManager::Client::PATH
  IFACE = "org.freedesktop.NetworkManager"

  def bus_with_version(version, owners: [FakeBus::SERVICE])
    FakeBus.new(owners: owners).add_object(PATH, IFACE, "Version" => version)
  end

  def test_connect_returns_client
    client = NetworkManager::Client.connect(bus: bus_with_version("1.46.0"))
    assert_instance_of NetworkManager::Client, client
    assert_equal PATH, client.path
    assert_equal "1.46.0", client.version
  end

  def test_module_connect_delegates_to_client
    assert_instance_of NetworkManager::Client, NetworkManager.connect(bus: bus_with_version("1.46.0"))
  end

  def test_minimum_version_is_accepted
    assert NetworkManager::Client.connect(bus: bus_with_version("1.30.0"))
  end

  def test_development_versions_are_compared
    assert NetworkManager::Client.connect(bus: bus_with_version("1.47.2-dev"))
  end

  def test_daemon_not_running_raises_and_closes_bus
    bus = bus_with_version("1.46.0", owners: [])
    error = assert_raises(NetworkManager::DaemonUnavailable) { NetworkManager::Client.connect(bus: bus) }
    assert_match(/not running/, error.message)
    assert_predicate bus, :closed?
  end

  def test_old_version_raises_unsupported_version
    bus = bus_with_version("1.28.4")
    error = assert_raises(NetworkManager::UnsupportedVersion) { NetworkManager::Client.connect(bus: bus) }
    assert_match(/1\.28\.4/, error.message)
    assert_match(/skip_version_check/, error.message)
    assert_predicate bus, :closed?
  end

  def test_unparseable_version_raises_unsupported_version
    assert_raises(NetworkManager::UnsupportedVersion) do
      NetworkManager::Client.connect(bus: bus_with_version("not-a-version"))
    end
  end

  def test_version_check_can_be_skipped
    client = NetworkManager::Client.connect(bus: bus_with_version("1.20.0"), skip_version_check: true)
    assert_equal "1.20.0", client.version
  end

  def test_close_closes_bus
    bus = bus_with_version("1.46.0")
    NetworkManager::Client.connect(bus: bus).close
    assert_predicate bus, :closed?
  end
end
