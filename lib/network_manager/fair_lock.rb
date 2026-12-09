# frozen_string_literal: true

module NetworkManager
  # A FIFO ticket lock: threads acquire it in arrival order. Ruby's Mutex is not
  # fair, and a thread calling in a tight loop can starve the others for many
  # seconds (see docs/decisions/0001-threading.md).
  #
  # @api private
  class FairLock
    def initialize
      @mutex = Mutex.new
      @turn = ConditionVariable.new
      @next_ticket = 0
      @serving = 0
      @owner = nil
    end

    # Runs the block while holding the lock. Re-entrant for the owning thread,
    # so a nested call from the same thread does not deadlock.
    def synchronize
      return yield if @owner == Thread.current

      ticket = @mutex.synchronize do
        t = @next_ticket
        @next_ticket += 1
        @turn.wait(@mutex) until @serving == t
        @owner = Thread.current
        t
      end
      begin
        yield
      ensure
        @mutex.synchronize do
          @owner = nil
          @serving = ticket + 1
          @turn.broadcast
        end
      end
    end
  end
end
