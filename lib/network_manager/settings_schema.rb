# frozen_string_literal: true

module NetworkManager
  # The connection settings the gem understands, with the Ruby name, D-Bus
  # name and type of each property. Anything not listed here is still read
  # and written losslessly as a {RawValue}.
  #
  # @api private
  module SettingsSchema
    Setting = Struct.new(:ruby_name, :dbus_name, :properties, :legacy_keys)
    Property = Struct.new(:ruby_name, :dbus_name, :type)

    module_function

    # props: {ruby_name => type} or {ruby_name => [type, "dbus-name"]}
    def setting(ruby_name, dbus_name, props, legacy_keys: [])
      properties = props.map do |name, spec|
        type, dbus = Array(spec)
        Property.new(name, dbus || name.to_s.tr("_", "-"), type)
      end
      Setting.new(ruby_name, dbus_name, properties.to_h { |p| [p.ruby_name, p] }, legacy_keys)
    end

    IP_COMMON = {
      method: :enum,
      gateway: :string,
      dns_search: :strings,
      dns_options: :strings,
      dns_priority: :int32,
      ignore_auto_dns: :bool,
      ignore_auto_routes: :bool,
      never_default: :bool,
      may_fail: :bool,
      route_metric: :int64,
      route_table: :uint32,
      dhcp_hostname: :string,
      dhcp_send_hostname: :bool,
      dhcp_timeout: :int32
    }.freeze

    # "addresses"/"routes" are NetworkManager's deprecated duplicates of
    # address-data/route-data; it fills them in itself, so they are dropped on read.
    SETTINGS = [
      setting(:connection, "connection", {
        id: :string,
        uuid: :string,
        type: :connection_type,
        interface_name: :string,
        autoconnect: :bool,
        autoconnect_priority: :int32,
        autoconnect_retries: :int32,
        permissions: :strings,
        zone: :string,
        master: :string,
        slave_type: :string,
        secondaries: :strings,
        stable_id: :string,
        metered: :int32,
        multi_connect: :int32,
        auth_retries: :int32,
        wait_device_timeout: :int32,
        gateway_ping_timeout: :uint32,
        read_only: :bool,
        timestamp: :uint64
      }),
      setting(:ethernet, "802-3-ethernet", {
        mac_address: :mac,
        assigned_mac_address: :string,
        mac_address_blacklist: :strings,
        mtu: :uint32,
        auto_negotiate: :bool,
        speed: :uint32,
        duplex: :string,
        wake_on_lan: :uint32,
        port: :string
      }),
      setting(:wifi, "802-11-wireless", {
        ssid: :ssid,
        mode: :enum,
        band: :string,
        channel: :uint32,
        bssid: :mac,
        hidden: :bool,
        mac_address: :mac,
        assigned_mac_address: :string,
        mac_address_blacklist: :strings,
        mtu: :uint32,
        powersave: :uint32,
        seen_bssids: :strings,
        security: :string
      }),
      setting(:wifi_security, "802-11-wireless-security", {
        key_mgmt: :enum,
        auth_alg: :string,
        proto: :strings,
        pairwise: :strings,
        group: :strings,
        pmf: :int32,
        fils: :int32,
        psk: :secret,
        psk_flags: :uint32,
        wep_key0: :secret,
        wep_key1: :secret,
        wep_key2: :secret,
        wep_key3: :secret,
        wep_key_type: :uint32,
        wep_key_flags: :uint32,
        wep_tx_keyidx: :uint32,
        leap_username: :string,
        leap_password: :secret,
        leap_password_flags: :uint32,
        wps_method: :uint32
      }),
      setting(:ipv4, "ipv4", IP_COMMON.merge(
        addresses: [:ipv4_addresses, "address-data"],
        routes: [:ipv4_routes, "route-data"],
        dns: :ipv4_dns,
        dhcp_client_id: :string
      ), legacy_keys: %w[addresses routes]),
      setting(:ipv6, "ipv6", IP_COMMON.merge(
        addresses: [:ipv6_addresses, "address-data"],
        routes: [:ipv6_routes, "route-data"],
        dns: :ipv6_dns,
        addr_gen_mode: :int32,
        ip6_privacy: :int32,
        dhcp_duid: :string,
        token: :string
      ), legacy_keys: %w[addresses routes])
    ].freeze

    BY_RUBY_NAME = SETTINGS.to_h { |s| [s.ruby_name, s] }.freeze
    BY_DBUS_NAME = SETTINGS.to_h { |s| [s.dbus_name, s] }.freeze

    # Unknown keys whose names look like secrets are redacted on read.
    SECRET_NAME = /password|passwd|psk|secret|pin\z|wep-key\d/
  end
end
