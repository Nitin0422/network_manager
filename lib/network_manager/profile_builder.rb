# frozen_string_literal: true

require "securerandom"

module NetworkManager
  # Builds the settings hashes sent to NetworkManager when a profile is created
  # ({Settings#add}) or changed ({Connection#update}).
  #
  # @api private
  module ProfileBuilder
    # Profile types {build} supports.
    TYPES = %i[ethernet wifi].freeze

    module_function

    # Settings for a new profile: defaults, overridden by what the caller gives.
    # See {Settings#add} for the parameters.
    # @return [Hash{Symbol => Hash}]
    # @raise [ArgumentError]
    def build(type:, id:, interface_name: nil, ssid: nil, password: nil, **settings)
      raise ArgumentError, "type must be one of #{TYPES.inspect}, got #{type.inspect}" unless TYPES.include?(type)
      raise ArgumentError, "ssid: and password: are only for type: :wifi" if type != :wifi && (ssid || password)

      profile = merge(defaults(merge({}, settings)), shortcuts(ssid, password))
      profile = merge(profile, settings)
      merge(profile, connection: {id: id, type: type, interface_name: interface_name}.compact)
    end

    # Merges +changes+ into +base+, setting by setting and property by
    # property. A nil setting or property is removed. Both hashes may use Ruby
    # or D-Bus names.
    # @return [Hash{Symbol,String => Hash}] a new Hash
    def merge(base, changes)
      changes.each_with_object(base.dup) do |(name, props), merged|
        spec = SettingsCodec.setting_spec(name)
        key = spec ? spec.ruby_name : name
        if props.nil?
          merged.delete(key)
        elsif props.is_a?(Hash)
          merged[key] = merge_properties(spec, merged[key] || {}, props)
        else
          raise InvalidSettings, "#{SettingsCodec.setting_name(name)}: expected a Hash of properties"
        end
      end
    end

    # Whether +settings+ mentions a secret property, even with a nil value.
    def secrets?(settings)
      settings.any? do |name, props|
        spec = SettingsCodec.setting_spec(name)
        props.is_a?(Hash) && props.any? { |key, _| secret?(SettingsCodec.property_name(spec, key)) }
      end
    end

    def merge_properties(spec, base, changes)
      replaced = changes.keys.map { |key| SettingsCodec.property_name(spec, key) }
      base.reject { |key, _| replaced.include?(SettingsCodec.property_name(spec, key)) }.merge(changes).compact
    end

    def secret?(dbus_name)
      dbus_name.match?(SettingsSchema::SECRET_NAME) && !dbus_name.end_with?("-flags")
    end

    def defaults(given)
      {
        connection: {uuid: SecureRandom.uuid},
        ipv4: {method: ip_method(given[:ipv4])},
        ipv6: {method: ip_method(given[:ipv6])}
      }
    end

    # Like nmcli: static addresses mean a manual configuration unless the
    # caller says otherwise.
    def ip_method(given)
      given&.[](:addresses)&.any? ? :manual : :auto
    end

    def shortcuts(ssid, password)
      settings = {}
      settings[:wifi] = {ssid: ssid} if ssid
      settings[:wifi_security] = {key_mgmt: :wpa_psk, psk: password} if password
      settings
    end
  end
end
