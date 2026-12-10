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
      @epoch = 0
      @live = false
      @suspended = false
    end

    # @return [Boolean] whether cached values are trusted
    def live?
      @live && !@suspended
    end

    # Sends reads to D-Bus while the block runs. Used while the thread that
    # calls {#update} is busy. Entries are kept.
    def suspend
      @suspended = true
      yield
    ensure
      @suspended = false
    end

    # Turning the cache off also empties it.
    # @param value [Boolean]
    def live=(value)
      @mutex.synchronize do
        @live = value ? true : false
        forget_all unless @live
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
        [@epoch, @generations[key]]
      end
      loaded = yield
      @mutex.synchronize do
        @entries[key] = loaded.dup if @live && [@epoch, @generations[key]] == generation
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
        next forget_all unless path

        @epoch += 1 # also affects loads in progress, which have no entry yet
        [@entries, @generations].each { |table| table.delete_if { |(entry_path, _), _| entry_path == path } }
      end
    end

    private

    def forget_all
      @epoch += 1
      @entries.clear
      @generations.clear
    end
  end
end
