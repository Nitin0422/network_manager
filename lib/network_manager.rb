# frozen_string_literal: true

require "dbus"

require_relative "network_manager/version"
require_relative "network_manager/errors"
require_relative "network_manager/fair_lock"
require_relative "network_manager/property_cache"
require_relative "network_manager/bus"
require_relative "network_manager/signal_bus"
require_relative "network_manager/event_loop"
require_relative "network_manager/subscription"
require_relative "network_manager/dbus_object"
require_relative "network_manager/enums"
require_relative "network_manager/active_connection"
require_relative "network_manager/ip_config"
require_relative "network_manager/access_point"
require_relative "network_manager/device"
require_relative "network_manager/device/generic"
require_relative "network_manager/device/wired"
require_relative "network_manager/device/wireless"
require_relative "network_manager/activation_waiter"
require_relative "network_manager/wifi"
require_relative "network_manager/client"
require_relative "network_manager/secret"
require_relative "network_manager/raw_value"
require_relative "network_manager/settings_types"
require_relative "network_manager/settings_schema"
require_relative "network_manager/settings_codec"
require_relative "network_manager/profile_builder"
require_relative "network_manager/connection"
require_relative "network_manager/settings"

# Idiomatic Ruby interface to Linux NetworkManager over its D-Bus API.
#
#   nm = NetworkManager.connect
#   nm.version # => "1.46.0"
module NetworkManager
  # Connects to NetworkManager on the system bus.
  # @see Client.connect
  # @return [Client]
  def self.connect(**options)
    Client.connect(**options)
  end
end
