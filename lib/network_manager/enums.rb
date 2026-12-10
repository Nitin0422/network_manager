# frozen_string_literal: true

module NetworkManager
  # NetworkManager's numeric states and flags as Ruby symbols.
  #
  # Values a newer NetworkManager may add are returned as the raw Integer
  # rather than being hidden behind a catch-all symbol.
  module Enums
    # NMState: overall networking state ({Client#state}).
    STATE = {
      0 => :unknown,
      10 => :asleep,
      20 => :disconnected,
      30 => :disconnecting,
      40 => :connecting,
      50 => :connected_local,
      60 => :connected_site,
      70 => :connected_global
    }.freeze

    # NMConnectivityState: result of the connectivity check ({Client#connectivity}).
    CONNECTIVITY = {
      0 => :unknown,
      1 => :none,
      2 => :portal,
      3 => :limited,
      4 => :full
    }.freeze

    # NMActiveConnectionState ({ActiveConnection#state}).
    ACTIVE_CONNECTION_STATE = {
      0 => :unknown,
      1 => :activating,
      2 => :activated,
      3 => :deactivating,
      4 => :deactivated
    }.freeze

    # Results of GetPermissions ({Client#permissions}).
    PERMISSION = {
      "yes" => :yes,
      "no" => :no,
      "auth" => :auth
    }.freeze

    module_function

    # @param table [Hash] one of the tables above
    # @param value [Integer, String] raw value from D-Bus
    # @return [Symbol, Integer, String] the symbol, or +value+ itself if unknown
    def symbol(table, value)
      table.fetch(value, value)
    end
  end
end
