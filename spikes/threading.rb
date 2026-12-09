# frozen_string_literal: true

# Task 3 spike: how does ruby-dbus behave when signals are received in a
# background thread while other threads make method calls?
#
#   bundle exec ruby spikes/threading.rb shared 30    # one connection for everything
#   bundle exec ruby spikes/threading.rb split 150    # loop connection + call connection
#
# Signal source: a thread repeatedly adds and deletes an "nmrb-test-spike"
# profile with nmcli; each produces Settings.NewConnection / ConnectionRemoved.
# Callers: CALLERS threads doing Properties.Get on NetworkManager in a tight loop.
# Not shipped; spikes/ is gitignored.

require "dbus"
require "open3"

$stdout.sync = true
MODE = ARGV.fetch(0, "split")
DURATION = Integer(ARGV.fetch(1, "30"))
CALLERS = 4
STALL_SECONDS = 2.0

NM = "org.freedesktop.NetworkManager"
NM_PATH = "/org/freedesktop/NetworkManager"
SETTINGS_PATH = "#{NM_PATH}/Settings"
SETTINGS_IFACE = "#{NM}.Settings"

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def settings_rule(member)
  DBus::MatchRule.new.tap do |mr|
    mr.type = "signal"
    mr.interface = SETTINGS_IFACE
    mr.path = SETTINGS_PATH
    mr.member = member
  end
end

# A minimal replacement for DBus::Main that owns one connection exclusively and
# can run commands (e.g. AddMatch) on the loop thread, woken via a self-pipe.
class OwnedLoop
  def initialize(bus)
    @bus = bus
    @reader, @writer = IO.pipe
    @commands = Queue.new
    @stop = false
  end

  def submit(&block)
    done = Queue.new
    @commands << -> { done << block.call }
    @writer.write_nonblock(".", exception: false)
    done.pop
  end

  def stop
    @stop = true
    @writer.write_nonblock(".", exception: false)
  end

  def run
    queue = @bus.message_queue
    until @stop
      ready, = IO.select([queue.socket, @reader], nil, nil, 1)
      next unless ready
      if ready.include?(@reader)
        @reader.read_nonblock(1024, exception: false)
        @commands.pop.call until @commands.empty?
      end
      next unless ready.include?(queue.socket)
      queue.buffer_from_socket_nonblock
      while (msg = queue.message_from_buffer_nonblock)
        @bus.process(msg)
      end
    end
  end
end

# FIFO ticket lock: threads acquire in arrival order (Ruby's Mutex is not fair).
class FairLock
  def initialize
    @mutex = Mutex.new
    @turn = ConditionVariable.new
    @next_ticket = 0
    @serving = 0
  end

  def synchronize
    ticket = @mutex.synchronize { (@next_ticket += 1) - 1 }
    @mutex.synchronize { @turn.wait(@mutex) until @serving == ticket }
    begin
      yield
    ensure
      @mutex.synchronize do
        @serving += 1
        @turn.broadcast
      end
    end
  end
end

LOCK_CLASS = (ENV["FAIR"] == "1") ? FairLock : Mutex

stats = Hash.new(0)
latencies = []
stats_mutex = Mutex.new
record = ->(key, n = 1) { stats_mutex.synchronize { stats[key] += n } }

case MODE
when "shared"
  bus = DBus::ASystemBus.new
  call_bus = bus
  call_lock = LOCK_CLASS.new # serialise callers; the loop still reads unlocked
  bus.add_match(settings_rule("NewConnection")) { record.call(:signal_new) }
  bus.add_match(settings_rule("ConnectionRemoved")) { record.call(:signal_removed) }
  main = DBus::Main.new
  main << bus
  loop_thread = Thread.new { main.run }
  stopper = -> { main.quit }
  subscribe_later = nil
when "split"
  sig_bus = DBus::ASystemBus.new
  call_bus = DBus::ASystemBus.new
  call_lock = LOCK_CLASS.new
  owned = OwnedLoop.new(sig_bus)
  loop_thread = Thread.new { owned.run }
  # Subscriptions are executed on the loop thread, even while it runs.
  owned.submit do
    sig_bus.add_match(settings_rule("NewConnection")) do
      record.call(:signal_new)
      # A callback that calls back into the API (via the call connection).
      call_lock.synchronize { call_bus[NM][NM_PATH][NM]["Version"] }
      record.call(:callback_api_calls)
    end
    sig_bus.add_match(settings_rule("ConnectionRemoved")) { record.call(:signal_removed) }
  end
  stopper = -> { owned.stop }
  subscribe_later = lambda do
    owned.submit do
      mr = DBus::MatchRule.new.tap do |r|
        r.type = "signal"
        r.interface = "org.freedesktop.DBus.Properties"
        r.member = "PropertiesChanged"
        r.path = SETTINGS_PATH
      end
      sig_bus.add_match(mr) { record.call(:late_subscription_signals) }
    end
  end
when "baseline"
  # No signal connection, no loop: callers only. Isolates daemon/ruby-dbus call latency.
  call_bus = DBus::ASystemBus.new
  call_lock = LOCK_CLASS.new
  loop_thread = Thread.new {}
  stopper = -> {}
  subscribe_later = nil
else
  abort "mode must be shared, split or baseline"
end

puts "creating proxy (introspection call)..."
nm_iface = call_lock.synchronize { call_bus[NM][NM_PATH][NM] }
puts "proxy ready"
T0 = now
deadline = now + DURATION
puts "mode=#{MODE} duration=#{DURATION}s callers=#{CALLERS} lock=#{LOCK_CLASS}"

lock_waits = []
last_progress = now
callers = Array.new(CALLERS) do
  Thread.new do
    while now < deadline
      wait_started = now
      begin
        call_lock.synchronize do
          call_started = now
          nm_iface["Version"]
          finished = now
          stats_mutex.synchronize do
            lock_waits << (call_started - wait_started)
            latencies << (finished - call_started)
            last_progress = finished
          end
        end
        record.call(:calls_ok)
      rescue => e
        record.call(:"call_error_#{e.class}")
      end
    end
  end
end

# Deadlock detector: no call completed anywhere for STALL_SECONDS.
watchdog = Thread.new do
  while now < deadline
    sleep 0.5
    gap = now - stats_mutex.synchronize { last_progress }
    next unless gap > STALL_SECONDS
    record.call(:no_progress_windows)
    puts format("  NO PROGRESS for %.1fs at t=%.1fs", gap, now - T0)
    sleep STALL_SECONDS
  end
end

generator = Thread.new do
  while now < deadline - 2
    _, _, st = Open3.capture3("nmcli", "connection", "add", "type", "dummy", "ifname", "nmrb-spike0",
      "con-name", "nmrb-test-spike", "connection.autoconnect", "no")
    record.call(:profiles_added) if st.success?
    _, _, st = Open3.capture3("nmcli", "connection", "delete", "nmrb-test-spike")
    record.call(:profiles_deleted) if st.success?
  end
end

sleep [5, DURATION / 4].min
subscribe_later&.call

callers.each(&:join)
watchdog.join
generator.join
sleep 2 # let the last signals arrive
stop_started = now
stopper.call
joined = loop_thread.join(3)
stats[:stop_ms] = joined ? ((now - stop_started) * 1000).round : "did not stop within 3s"

sorted = latencies.sort
pct = ->(p) { sorted.empty? ? 0 : (sorted[(sorted.size * p).floor.clamp(0, sorted.size - 1)] * 1000).round(1) }
stats[:latency_ms_p50] = pct.call(0.50)
stats[:latency_ms_p99] = pct.call(0.99)
stats[:latency_ms_max] = sorted.empty? ? 0 : (sorted.last * 1000).round(1)
waits = lock_waits.sort
stats[:lock_wait_ms_p99] = waits.empty? ? 0 : (waits[(waits.size * 0.99).floor] * 1000).round(1)
stats[:lock_wait_ms_max] = waits.empty? ? 0 : (waits.last * 1000).round(1)
stats[:signals_missed_new] = stats[:profiles_added] - stats[:signal_new]
stats[:signals_missed_removed] = stats[:profiles_deleted] - stats[:signal_removed]
stats.sort.each { |k, v| puts format("  %-28s %s", k, v) }
