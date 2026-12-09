# frozen_string_literal: true

module NetworkManager
  # Caches D-Bus property values per object path and interface.
  #
  # The cache is only used while it is {#live?}: that is, while an event loop
  # is running and feeding it PropertiesChanged signals through {#update}.
  # Otherwise every read goes to D-Bus, so values are never silently stale.
  #
  # @api private
  class PropertyCache
    def initialize
      @mutex = Mutex.new
      @entries = {}
      @generations = Hash.new(0)
      @live = false
    end

    # @return [Boolean] whether cached values are trusted
    def live?
      @live
    end

    # Turning the cache off also empties it.
    # @param value [Boolean]
    def live=(value)
      @mutex.synchronize do
        @live = value ? true : false
        @entries.clear unless @live
      end
    end

    # Returns the cached properties for +path+ and +interface+, or yields to
    # load them (a GetAll call). The block runs outside the lock. Its result is
    # cached only if no {#update} or {#invalidate} touched the entry meanwhile,
    # so a slow load can't overwrite newer data from a signal.
    #
    # @return [Hash{String => Object}] a copy of the properties
    def fetch(path, interface)
      return yield unless live?

      key = [path, interface]
      generation = @mutex.synchronize do
        return @entries[key].dup if @entries.key?(key)
        @generations[key]
      end
      loaded = yield
      @mutex.synchronize do
        @entries[key] = loaded.dup if @live && @generations[key] == generation
      end
      loaded
    end

    # Applies a PropertiesChanged signal. Ignored for entries not yet cached.
    # @param changed [Hash{String => Object}]
    # @param invalidated [Array<String>] properties whose new value was not sent
    def update(path, interface, changed, invalidated = [])
      key = [path, interface]
      @mutex.synchronize do
        @generations[key] += 1
        entry = @entries[key] or return
        entry.merge!(changed)
        invalidated.each { |name| entry.delete(name) }
      end
    end

    # Drops cached data for one object path (all interfaces), or for everything.
    # @param path [String, nil]
    def invalidate(path = nil)
      @mutex.synchronize do
        keys = path ? @entries.keys.select { |(p, _)| p == path } : @entries.keys
        keys.each do |key|
          @entries.delete(key)
          @generations[key] += 1
        end
      end
    end
  end
end
