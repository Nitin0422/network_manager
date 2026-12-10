# frozen_string_literal: true

module NetworkManager
  # Receives NetworkManager's signals, keeps the {PropertyCache} current and
  # calls the subscribed handlers, all on one thread. Used through
  # {Client#run}, {Client#run_in_background} and {Client#stop}.
  #
  # @api private
  class EventLoop
    # How long {#stop} waits for a running callback, in seconds.
    STOP_TIMEOUT = 1

    # A subscribed callback. A nil path matches every object.
    Handler = Struct.new(:path, :interface, :member, :callback, :active) do
      def match?(event)
        active && event.member == member && event.interface == interface && (path.nil? || event.path == path)
      end
    end

    # State of one run, from start to finish. +finished+ is a Queue that is
    # closed at the end: unlike a Mutex, it may be waited on in a trap handler.
    Run = Struct.new(:source, :reader, :writer, :finished, :background, :thread, :stopping)

    # @param property_cache [PropertyCache]
    # @param connect [#call] returns a connected signal source (see {SignalBus})
    def initialize(property_cache, connect: -> { SignalBus.new })
      @cache = property_cache
      @connect = connect
      @mutex = Mutex.new
      @handlers = []
      @run = nil
      @on_error = ->(error) { warn "network_manager: #{error.full_message(highlight: false)}" }
    end

    # @return [Boolean]
    def running?
      !@run.nil?
    end

    # Handles events on the calling thread until {#stop} is called.
    # @return [void]
    # @raise [InvalidState] already running
    # @raise [DaemonUnavailable] the system bus can't be reached, or was lost
    def run
      execute(start(background: false))
    end

    # Handles events on a new thread. Events sent after this returns are received.
    # @return [void]
    # @raise (see #run)
    def run_in_background
      run = start(background: true)
      Thread.new do
        Thread.current.name = "network_manager"
        execute(run)
      rescue => e
        report(e) # nobody is waiting for this thread
      end
      nil
    end

    # Ends the loop, after the current callback if there is one. Safe to call
    # from any thread, from a callback and from a signal trap.
    # @return [Boolean] whether the loop has ended. False if called from a
    #   callback, or if one was still running after {STOP_TIMEOUT}.
    def stop
      run = @run or return true

      run.stopping = true
      wake(run)
      return false if run.thread == Thread.current

      run.finished.pop(timeout: STOP_TIMEOUT)
      return false unless run.finished.closed?

      run.thread&.join if run.background
      true
    end

    # Calls the block on the loop thread for each matching signal.
    # @param path [String, nil] nil matches every object
    # @yieldparam event [SignalBus::Event]
    # @return [Handler] pass it to {#unsubscribe}
    def subscribe(interface:, member:, path: nil, &callback)
      raise ArgumentError, "a block is required" unless callback

      handler = Handler.new(path, interface, member, callback, true)
      @mutex.synchronize { @handlers += [handler] }
      handler
    end

    # The handler is not called any more once this returns, unless its
    # callback is running right now.
    # @param handler [Handler]
    # @return [void]
    def unsubscribe(handler)
      handler.active = false
      @mutex.synchronize { @handlers = @handlers.reject { |other| other.equal?(handler) } }
      nil
    end

    # Sets what happens with exceptions raised by callbacks.
    # @yieldparam error [StandardError]
    # @return [void]
    def on_error(&handler)
      raise ArgumentError, "a block is required" unless handler

      @on_error = handler
      nil
    end

    private

    def start(background:)
      @mutex.synchronize do
        raise InvalidState, "the event loop is already running" if @run

        source = @connect.call
        reader, writer = IO.pipe
        # From here on every change is signalled, so cached values stay correct.
        @cache.live = true
        @run = Run.new(source, reader, writer, Queue.new, background, nil, false)
      end
    end

    def execute(run)
      run.thread = Thread.current
      until run.stopping
        ready, = IO.select([run.source.io, run.reader])
        next unless ready.include?(run.source.io)

        run.source.read_events.each do |event|
          break if run.stopping

          handle(event)
        end
      end
      nil
    ensure
      finish(run)
    end

    def finish(run)
      @cache.live = false
      [run.source, run.reader, run.writer].each(&:close)
    ensure
      @run = nil
      run.finished.close
    end

    def wake(run)
      run.writer.write_nonblock(".", exception: false)
    rescue IOError, SystemCallError
      nil # the loop has just ended
    end

    def handle(event)
      update_cache(event)
      handlers = @handlers.select { |handler| handler.match?(event) }
      return if handlers.empty?

      # The cache gets no updates while callbacks occupy this thread.
      @cache.suspend do
        handlers.each { |handler| call(handler, event) if handler.active }
      end
    end

    def call(handler, event)
      handler.callback.call(event)
    rescue => e
      report(e)
    end

    def update_cache(event)
      case [event.interface, event.member]
      when [Bus::PROPERTIES, "PropertiesChanged"] then @cache.update(event.path, *event.params)
      when ["org.freedesktop.DBus.ObjectManager", "InterfacesRemoved"] then @cache.invalidate(event.params.first)
      when [Bus::DBUS_SERVICE, SignalBus::OWNER_CHANGED] then @cache.invalidate # NetworkManager (re)started or quit
      end
    end

    def report(error)
      @on_error.call(error)
    rescue => e
      warn "network_manager: the on_error handler failed: #{e.full_message(highlight: false)}"
      warn "network_manager: while handling: #{error.full_message(highlight: false)}"
    end
  end
end
