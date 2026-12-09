# frozen_string_literal: true

require "dbus"

module NetworkManager
  # A setting value the gem has no schema for, kept with its exact D-Bus type
  # so it can be sent back unchanged. Profiles read from NetworkManager carry
  # unknown keys this way. Build one yourself to set a key the gem doesn't know:
  #
  #   NetworkManager::RawValue.new("u", 3)
  class RawValue
    # @return [DBus::Data::Variant]
    attr_reader :variant

    # @param variant [DBus::Data::Variant]
    # @param secret [Boolean] redact the value in {#inspect}
    # @return [RawValue]
    def self.from_variant(variant, secret: false)
      allocate.tap do |raw|
        raw.instance_variable_set(:@variant, variant)
        raw.instance_variable_set(:@secret, secret)
      end
    end

    # @param signature [String] D-Bus type, e.g. "u", "as", "aa{sv}"
    # @param value [Object] plain Ruby value of that type
    # @param secret [Boolean] redact the value in {#inspect}
    def initialize(signature, value, secret: false)
      @variant = DBus::Data::Variant.new(value, member_type: signature)
      @secret = secret
    end

    # @return [Boolean] whether the value is a secret (redacted in {#inspect})
    def secret?
      @secret ? true : false
    end

    # @return [String] the D-Bus signature
    def signature
      variant.member_type.to_s
    end

    # @return [Object] the plain Ruby value
    def value
      variant.value
    end

    # Equal when both signature and value are equal.
    def ==(other)
      other.is_a?(RawValue) && other.signature == signature && other.value == value
    end
    alias_method :eql?, :==

    # @return [Integer]
    def hash
      [signature, value].hash
    end

    # @return [String]
    def inspect
      shown = secret? ? Secret::REDACTED : value.inspect
      "#<#{self.class.name} #{signature} #{shown}>"
    end
  end
end
