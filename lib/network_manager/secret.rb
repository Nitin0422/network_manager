# frozen_string_literal: true

module NetworkManager
  # A secret setting value (Wi-Fi password, PIN...). It never shows its value in
  # +inspect+ or +to_s+, so it can't leak into logs, exceptions or a REPL by accident.
  #
  #   settings[:wifi_security][:psk]         # => #<NetworkManager::Secret [REDACTED]>
  #   settings[:wifi_security][:psk].reveal  # => "hunter22"
  class Secret
    # What a secret shows instead of its value.
    REDACTED = "[REDACTED]"

    # @param value [String]
    def initialize(value)
      @value = value.to_s.dup.freeze
      freeze
    end

    # @return [String] the actual secret
    def reveal
      @value
    end

    # @return [String] "[REDACTED]"
    def to_s
      REDACTED
    end

    # @return [String]
    def inspect
      "#<#{self.class.name} #{REDACTED}>"
    end

    # Secrets are equal when their values are equal.
    def ==(other)
      other.is_a?(Secret) && other.reveal == @value
    end
    alias_method :eql?, :==

    # @return [Integer]
    def hash
      [self.class, @value].hash
    end
  end
end
