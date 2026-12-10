# frozen_string_literal: true

module NetworkManager
  # Converts connection settings between idiomatic Ruby hashes and the
  # exactly-typed +a{sa{sv}}+ structure NetworkManager uses.
  #
  #   SettingsCodec.encode(
  #     connection: {id: "office", type: :ethernet, interface_name: "eth0"},
  #     ipv4: {method: :manual, addresses: ["10.0.0.5/24"], gateway: "10.0.0.1", dns: ["1.1.1.1"]}
  #   )
  #
  # Settings and properties listed in {SettingsSchema} get Ruby names and
  # types. Everything else is kept as a {RawValue} with its exact D-Bus type,
  # so +encode(decode(data))+ sends back what NetworkManager sent.
  # Secrets are wrapped in {Secret}.
  #
  # @api private
  module SettingsCodec
    module_function

    # @param settings [Hash{Symbol,String => Hash}] Ruby settings; +nil+
    #   property values are omitted
    # @return [Hash{String => Hash{String => DBus::Data::Variant}}] ready to
    #   send as +a{sa{sv}}+
    # @raise [InvalidSettings] for values of the wrong type or unknown
    #   properties given without a {RawValue}
    def encode(settings)
      raise InvalidSettings, "settings must be a Hash, got #{settings.inspect}" unless settings.is_a?(Hash)

      settings.to_h do |name, props|
        spec = setting_spec(name)
        dbus_name = setting_name(name)
        raise InvalidSettings, "#{dbus_name}: expected a Hash of properties" unless props.is_a?(Hash)

        [dbus_name, encode_setting(spec, dbus_name, props)]
      end
    end

    # @param data [DBus::Data::Array, Hash] exact +a{sa{sv}}+ data, as returned
    #   by a {Bus#call} with +exact: true+, or the output of {encode}
    # @return [Hash{Symbol => Hash{Symbol => Object}}]
    def decode(data)
      variant_dict(data).to_h do |dbus_name, props|
        spec = SettingsSchema::BY_DBUS_NAME[dbus_name]
        ruby_name = spec ? spec.ruby_name : ruby_key(dbus_name)
        [ruby_name, decode_setting(spec, variant_dict(props))]
      end
    end

    # --- encoding ---------------------------------------------------------

    def encode_setting(spec, dbus_name, props)
      props.each_with_object({}) do |(key, value), out|
        next if value.nil?

        prop = spec&.properties&.[](key)
        path = "#{dbus_name}.#{prop ? prop.dbus_name : dbus_key(key)}"
        if value.is_a?(RawValue)
          out[prop ? prop.dbus_name : dbus_key(key)] = value.variant
        elsif prop
          encode_property(prop, path, value, out)
        else
          raise InvalidSettings, "#{path}: unknown property; pass NetworkManager::RawValue.new(signature, value)"
        end
      end
    end

    def encode_property(prop, path, value, out)
      if %i[ipv4_dns ipv6_dns].include?(prop.type) && dns_needs_dns_data?(value)
        # Entries like "1.1.1.1#cloudflare-dns.com" only fit the newer dns-data key.
        out["dns-data"] = SettingsTypes.variant("as", SettingsTypes.fetch(:strings).encoder.call(path, value))
        return
      end

      type = SettingsTypes.fetch(prop.type)
      out[prop.dbus_name] = SettingsTypes.variant(type.signature, type.encoder.call(path, value))
    end

    def dns_needs_dns_data?(value)
      value.is_a?(Array) && value.any? { |entry| entry.to_s.include?("#") }
    end

    # --- decoding ---------------------------------------------------------

    def decode_setting(spec, props)
      by_dbus = spec ? spec.properties.values.to_h { |p| [p.dbus_name, p] } : {}
      props = drop_legacy_duplicates(spec, props)

      props.to_h do |key, variant|
        if key == "dns-data" && by_dbus.key?("dns")
          [:dns, variant.value]
        elsif (prop = by_dbus[key])
          [prop.ruby_name, decode_property(prop, variant)]
        else
          [ruby_key(key), RawValue.from_variant(variant, secret: key.match?(SettingsSchema::SECRET_NAME))]
        end
      end
    end

    def decode_property(prop, variant)
      type = SettingsTypes.fetch(prop.type)
      value = if SettingsTypes::NESTED.include?(prop.type)
        variant.exact_value.exact_value.map { |entry| variant_dict(entry) }
      else
        variant.value
      end
      type.decoder.call(value)
    end

    # NetworkManager sends deprecated copies of some properties (ipv4.addresses
    # next to ipv4.address-data, ipv4.dns next to ipv4.dns-data). Keep the modern one.
    def drop_legacy_duplicates(spec, props)
      return props unless spec

      dropped = spec.legacy_keys.select { |key| props.key?(key) }
      dropped << "dns" if props.key?("dns-data") && spec.properties.key?(:dns)
      props.except(*dropped)
    end

    # --- helpers ----------------------------------------------------------

    # Turns exact D-Bus dict data (a{s...}) into a Hash with String keys and
    # Data values. Hashes (already decoded dicts or encode output) pass through.
    def variant_dict(data)
      return data if data.is_a?(Hash)

      data.exact_value.to_h do |entry|
        key, value = entry.exact_value
        [key.value, value]
      end
    end

    def setting_spec(name)
      name.is_a?(Symbol) ? SettingsSchema::BY_RUBY_NAME[name] : SettingsSchema::BY_DBUS_NAME[name.to_s]
    end

    # @return [String] D-Bus name of a setting given by Ruby or D-Bus name
    def setting_name(name)
      setting_spec(name)&.dbus_name || dbus_key(name)
    end

    # @return [String] D-Bus name of a property given by Ruby or D-Bus name
    def property_name(spec, key)
      spec&.properties&.[](key)&.dbus_name || dbus_key(key)
    end

    # Symbols map dashes to underscores; Strings are used verbatim.
    def dbus_key(key)
      key.is_a?(Symbol) ? key.to_s.tr("_", "-") : key.to_s
    end

    def ruby_key(dbus_key)
      dbus_key.tr("-", "_").to_sym
    end
  end
end
