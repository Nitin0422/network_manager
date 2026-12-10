# frozen_string_literal: true

module NetworkManager
  # A callback registered with +on+, e.g. {Device#on}. It stays registered
  # until {#cancel} is called, also when the event loop is stopped and started.
  class Subscription
    # @api private
    def initialize(event_loop, handler)
      @event_loop = event_loop
      @handler = handler
    end

    # Stops calling the callback. May be called from any thread, also from the
    # callback itself, and more than once.
    # @return [void]
    def cancel
      @event_loop.unsubscribe(@handler)
    end

    # @return [Boolean] false once {#cancel} has been called
    def active?
      @handler.active
    end

    # @return [String]
    def inspect
      "#<#{self.class.name} #{@handler.member} #{active? ? "active" : "cancelled"}>"
    end
  end
end
