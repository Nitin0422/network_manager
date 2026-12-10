# frozen_string_literal: true

require "ipaddr"
require "dbus"

module NetworkManager
  # Conversions between idiomatic Ruby values and the exact D-Bus types
  # NetworkManager uses in connection settings. Each type has a D-Bus
  # signature, an encoder (Ruby -> DBus::Data::Variant) and a decoder (plain
  # D-Bus value -> Ruby).
  #
  # @api private
  module SettingsTypes
    Type = Struct.new(:signature, :encoder, :decoder)

    # connection.type values with friendlier Ruby names. Other types map
    # generically ("wifi-p2p" <-> :wifi_p2p).
    CONNECTION_TYPES = {
      ethernet: "802-3-ethernet",
      wifi: "802-11-wireless"
    }.freeze

    module_function

    def variant(signature, value)
      DBus::Data::Variant.new(value, member_type: signature)
    end

    def fail_value(path, value, expected)
      raise InvalidSettings, "#{path}: expected #{expected}, got #{value.inspect}"
    end

    def integer(path, value, min, max)
      return value if value.is_a?(Integer) && value.between?(min, max)
      fail_value(path, value, "an integer in #{min}..#{max}")
    end

    def string(path, value)
      case value
      when String then value
      when Symbol then value.to_s
      else fail_value(path, value, "a String")
      end
    end

    # Never shows the rejected value, which may be a real password.
    def secret_encode(path, value)
      return value.reveal if value.is_a?(Secret)
      return value if value.is_a?(String)

      raise InvalidSettings, "#{path}: expected a String or NetworkManager::Secret, got #{value.class}"
    end

    # :manual <-> "manual", :wpa_psk <-> "wpa-psk"
    def enum_encode(path, value)
      value.is_a?(Symbol) ? value.to_s.tr("_", "-") : string(path, value)
    end

    def enum_decode(value)
      value.tr("-", "_").to_sym
    end

    # IPv4 address <-> uint32 holding the address bytes in network order
    # (NetworkManager's legacy format, e.g. ipv4.dns).
    def ipv4_to_u32(path, text)
      addr = IPAddr.new(text)
      fail_value(path, text, "an IPv4 address") unless addr.ipv4?
      addr.hton.unpack1("L")
    rescue IPAddr::InvalidAddressError
      fail_value(path, text, "an IPv4 address")
    end

    def u32_to_ipv4(number)
      IPAddr.ntop([number].pack("L"))
    end

    def ipv6_to_bytes(path, text)
      addr = IPAddr.new(text)
      fail_value(path, text, "an IPv6 address") unless addr.ipv6?
      addr.hton.bytes
    rescue IPAddr::InvalidAddressError
      fail_value(path, text, "an IPv6 address")
    end

    # "10.0.0.5/24" -> ["10.0.0.5", 24]
    def split_prefix(path, text, family)
      address, prefix = string(path, text).split("/", 2)
      max = (family == :ipv4) ? 32 : 128
      fail_value(path, text, "\"address/prefix\"") unless prefix&.match?(/\A\d+\z/) && prefix.to_i <= max
      (family == :ipv4) ? ipv4_to_u32(path, address) : ipv6_to_bytes(path, address)
      [address, prefix.to_i]
    end

    def mac_encode(path, value)
      hex = string(path, value).delete(":-").downcase
      fail_value(path, value, "a MAC address like \"AA:BB:CC:DD:EE:FF\"") unless hex.match?(/\A\h{12}\z/)
      [hex].pack("H*").bytes
    end

    def mac_decode(bytes)
      bytes.map { |b| format("%02X", b) }.join(":")
    end

    def ssid_encode(path, value)
      string(path, value).b.bytes
    end

    # UTF-8 SSIDs become normal strings; anything else stays binary.
    def ssid_decode(bytes)
      raw = bytes.pack("C*")
      utf8 = raw.dup.force_encoding(Encoding::UTF_8)
      utf8.valid_encoding? ? utf8 : raw
    end

    # An a{sv} entry: known attributes use the given types, the rest must be RawValue.
    def attributes_encode(path, extra)
      extra.to_h do |key, value|
        fail_value("#{path}.#{key}", value, "a NetworkManager::RawValue") unless value.is_a?(RawValue)
        [key.to_s.tr("_", "-"), value.variant]
      end
    end

    def attributes_decode(entry, known)
      entry.except(*known).to_h { |k, v| [k.tr("-", "_").to_sym, RawValue.from_variant(v)] }
    end

    def address_encode(path, item, family)
      text, extra = item.is_a?(Hash) ? [item[:address], item.except(:address)] : [item, {}]
      address, prefix = split_prefix(path, text, family)
      {"address" => variant("s", address), "prefix" => variant("u", prefix)}.merge(attributes_encode(path, extra))
    end

    def address_decode(entry)
      text = "#{entry["address"].value}/#{entry["prefix"].value}"
      extra = attributes_decode(entry, %w[address prefix])
      extra.empty? ? text : {address: text, **extra}
    end

    ROUTE_KNOWN = {dest: "dest", next_hop: "next-hop", metric: "metric", table: "table"}.freeze

    def route_encode(path, item, family)
      fail_value(path, item, "a Hash like {dest: \"10.0.0.0/8\", next_hop: \"10.0.0.1\"}") unless item.is_a?(Hash) && item[:dest]
      address, prefix = split_prefix("#{path}.dest", item[:dest], family)
      entry = {"dest" => variant("s", address), "prefix" => variant("u", prefix)}
      entry["next-hop"] = variant("s", string("#{path}.next_hop", item[:next_hop])) if item[:next_hop]
      entry["metric"] = variant("u", integer("#{path}.metric", item[:metric], 0, 2**32 - 1)) if item[:metric]
      entry["table"] = variant("u", integer("#{path}.table", item[:table], 0, 2**32 - 1)) if item[:table]
      entry.merge(attributes_encode(path, item.except(*ROUTE_KNOWN.keys)))
    end

    def route_decode(entry)
      route = {dest: "#{entry["dest"].value}/#{entry["prefix"].value}"}
      route[:next_hop] = entry["next-hop"].value if entry.key?("next-hop")
      route[:metric] = entry["metric"].value if entry.key?("metric")
      route[:table] = entry["table"].value if entry.key?("table")
      route.merge(attributes_decode(entry, %w[dest prefix next-hop metric table]))
    end

    def list(path, value)
      return value if value.is_a?(Array)
      fail_value(path, value, "an Array")
    end

    def build
      int = ->(sig, min, max) { Type.new(sig, ->(p, v) { integer(p, v, min, max) }, ->(v) { v }) }
      ip_list = lambda do |sig, family, item_encoder, item_decoder|
        Type.new(sig,
          ->(p, v) { list(p, v).map { |item| item_encoder.call(p, item, family) } },
          ->(v) { v.map { |item| item_decoder.call(item) } })
      end
      {
        string: Type.new("s", ->(p, v) { string(p, v) }, ->(v) { v }),
        bool: Type.new("b", ->(p, v) { [true, false].include?(v) ? v : fail_value(p, v, "true or false") }, ->(v) { v }),
        int32: int.call("i", -2**31, 2**31 - 1),
        uint32: int.call("u", 0, 2**32 - 1),
        int64: int.call("x", -2**63, 2**63 - 1),
        uint64: int.call("t", 0, 2**64 - 1),
        strings: Type.new("as", ->(p, v) { list(p, v).map { |s| string(p, s) } }, ->(v) { v }),
        enum: Type.new("s", ->(p, v) { enum_encode(p, v) }, ->(v) { enum_decode(v) }),
        connection_type: Type.new("s",
          ->(p, v) { (v.is_a?(Symbol) && CONNECTION_TYPES[v]) || enum_encode(p, v) },
          ->(v) { CONNECTION_TYPES.key(v) || enum_decode(v) }),
        secret: Type.new("s", ->(p, v) { secret_encode(p, v) }, ->(v) { Secret.new(v) }),
        mac: Type.new("ay", ->(p, v) { mac_encode(p, v) }, ->(v) { mac_decode(v) }),
        ssid: Type.new("ay", ->(p, v) { ssid_encode(p, v) }, ->(v) { ssid_decode(v) }),
        ipv4_addresses: ip_list.call("aa{sv}", :ipv4, method(:address_encode), method(:address_decode)),
        ipv6_addresses: ip_list.call("aa{sv}", :ipv6, method(:address_encode), method(:address_decode)),
        ipv4_routes: ip_list.call("aa{sv}", :ipv4, method(:route_encode), method(:route_decode)),
        ipv6_routes: ip_list.call("aa{sv}", :ipv6, method(:route_encode), method(:route_decode)),
        ipv4_dns: Type.new("au", ->(p, v) { list(p, v).map { |ip| ipv4_to_u32(p, ip) } }, ->(v) { v.map { |n| u32_to_ipv4(n) } }),
        ipv6_dns: Type.new("aay", ->(p, v) { list(p, v).map { |ip| ipv6_to_bytes(p, ip) } },
          ->(v) { v.map { |b| IPAddr.new_ntoh(b.pack("C*")).to_s } })
      }.freeze
    end

    # Types whose decoder needs the D-Bus value with nested variants kept
    # (a{sv} entries), rather than fully plain values.
    NESTED = %i[ipv4_addresses ipv6_addresses ipv4_routes ipv6_routes].freeze

    TYPES = build

    # @return [Type]
    def fetch(name)
      TYPES.fetch(name)
    end
  end
end
