# frozen_string_literal: true

# In-memory stand-in for NetworkManager::SignalBus: #emit delivers an event to
# the event loop. Can be opened again after it was closed.
class FakeSignalBus
  attr_reader :io, :opened

  def initialize
    @events = Queue.new
    @opened = 0
  end

  def open
    @io, @writer = IO.pipe
    @opened += 1
    self
  end

  def emit(path, interface, member, *params)
    @events << NetworkManager::SignalBus::Event.new(path, interface, member, params)
    @writer.write(".")
  end

  # Makes the next read fail, as if the bus connection was lost.
  def disconnect
    @events << :disconnect
    @writer.write(".")
  end

  def read_events
    @io.read_nonblock(1024)
    Array.new(@events.size) { @events.pop }.each do |event|
      raise NetworkManager::DaemonUnavailable, "lost connection" if event == :disconnect
    end
  end

  def close
    @io.close
    @writer.close
  end

  def closed?
    @io.closed?
  end
end
