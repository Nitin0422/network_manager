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

    # NMActiveConnectionStateReason: why an active connection changed its state
    # (passed to its +:state_changed+ event).
    ACTIVE_CONNECTION_STATE_REASON = {
      0 => :unknown, 1 => :none, 2 => :user_disconnected, 3 => :device_disconnected,
      4 => :service_stopped, 5 => :ip_config_invalid, 6 => :connect_timeout,
      7 => :service_start_timeout, 8 => :service_start_failed, 9 => :no_secrets,
      10 => :login_failed, 11 => :connection_removed, 12 => :dependency_failed,
      13 => :device_realize_failed, 14 => :device_removed
    }.freeze

    # NMDeviceType ({Device#type}).
    DEVICE_TYPE = {
      0 => :unknown, 1 => :ethernet, 2 => :wifi, 5 => :bluetooth, 6 => :olpc_mesh,
      7 => :wimax, 8 => :modem, 9 => :infiniband, 10 => :bond, 11 => :vlan, 12 => :adsl,
      13 => :bridge, 14 => :generic, 15 => :team, 16 => :tun, 17 => :ip_tunnel,
      18 => :macvlan, 19 => :vxlan, 20 => :veth, 21 => :macsec, 22 => :dummy, 23 => :ppp,
      24 => :ovs_interface, 25 => :ovs_port, 26 => :ovs_bridge, 27 => :wpan,
      28 => :six_lowpan, 29 => :wireguard, 30 => :wifi_p2p, 31 => :vrf, 32 => :loopback
    }.freeze

    # NMDeviceState ({Device#state}).
    DEVICE_STATE = {
      0 => :unknown, 10 => :unmanaged, 20 => :unavailable, 30 => :disconnected,
      40 => :prepare, 50 => :config, 60 => :need_auth, 70 => :ip_config, 80 => :ip_check,
      90 => :secondaries, 100 => :activated, 110 => :deactivating, 120 => :failed
    }.freeze

    # NMDeviceStateReason: why a device entered its current state ({Device#state_reason}).
    DEVICE_STATE_REASON = {
      0 => :none, 1 => :unknown, 2 => :now_managed, 3 => :now_unmanaged, 4 => :config_failed,
      5 => :ip_config_unavailable, 6 => :ip_config_expired, 7 => :no_secrets,
      8 => :supplicant_disconnect, 9 => :supplicant_config_failed, 10 => :supplicant_failed,
      11 => :supplicant_timeout, 12 => :ppp_start_failed, 13 => :ppp_disconnect, 14 => :ppp_failed,
      15 => :dhcp_start_failed, 16 => :dhcp_error, 17 => :dhcp_failed, 18 => :shared_start_failed,
      19 => :shared_failed, 20 => :autoip_start_failed, 21 => :autoip_error, 22 => :autoip_failed,
      23 => :modem_busy, 24 => :modem_no_dial_tone, 25 => :modem_no_carrier, 26 => :modem_dial_timeout,
      27 => :modem_dial_failed, 28 => :modem_init_failed, 29 => :gsm_apn_failed,
      30 => :gsm_registration_not_searching, 31 => :gsm_registration_denied,
      32 => :gsm_registration_timeout, 33 => :gsm_registration_failed, 34 => :gsm_pin_check_failed,
      35 => :firmware_missing, 36 => :removed, 37 => :sleeping, 38 => :connection_removed,
      39 => :user_requested, 40 => :carrier, 41 => :connection_assumed, 42 => :supplicant_available,
      43 => :modem_not_found, 44 => :bt_failed, 45 => :gsm_sim_not_inserted,
      46 => :gsm_sim_pin_required, 47 => :gsm_sim_puk_required, 48 => :gsm_sim_wrong,
      49 => :infiniband_mode, 50 => :dependency_failed, 51 => :br2684_failed,
      52 => :modem_manager_unavailable, 53 => :ssid_not_found, 54 => :secondary_connection_failed,
      55 => :dcb_fcoe_failed, 56 => :teamd_control_failed, 57 => :modem_failed,
      58 => :modem_available, 59 => :sim_pin_incorrect, 60 => :new_activation, 61 => :parent_changed,
      62 => :parent_managed_changed, 63 => :ovsdb_failed, 64 => :ip_address_duplicate,
      65 => :ip_method_unsupported, 66 => :sriov_configuration_failed, 67 => :peer_not_found
    }.freeze

    # NM80211Mode ({Device::Wireless#mode}).
    WIFI_MODE = {0 => :unknown, 1 => :adhoc, 2 => :infrastructure, 3 => :ap, 4 => :mesh}.freeze

    # NMSettingsConnectionFlags, by bit ({Connection#flags}).
    CONNECTION_FLAGS = {
      0x1 => :unsaved,
      0x2 => :nm_generated,
      0x4 => :volatile,
      0x8 => :external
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

    # @param table [Hash{Integer => Symbol}] a table of single-bit flags
    # @param value [Integer] raw bit field from D-Bus
    # @return [Array<Symbol, Integer>] the flags that are set, lowest bit
    #   first; unknown bits are returned as Integers
    def flags(table, value)
      (0...value.bit_length).map { |bit| 1 << bit }.select { |bit| value.anybits?(bit) }.map { |bit| symbol(table, bit) }
    end
  end
end
