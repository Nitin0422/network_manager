# frozen_string_literal: true

require "test_helper"

class NetworkManagerTest < Minitest::Test
  def test_version_is_semver
    assert_match(/\A\d+\.\d+\.\d+/, NetworkManager::VERSION)
  end

  def test_loads_dbus_dependency
    assert defined?(DBus), "ruby-dbus should be loaded by require \"network_manager\""
  end
end
