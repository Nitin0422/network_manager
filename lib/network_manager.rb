# frozen_string_literal: true

require "dbus"

require_relative "network_manager/version"
require_relative "network_manager/errors"
require_relative "network_manager/fair_lock"
require_relative "network_manager/property_cache"
require_relative "network_manager/bus"
require_relative "network_manager/dbus_object"

# Idiomatic Ruby interface to Linux NetworkManager over its D-Bus API.
module NetworkManager
end
