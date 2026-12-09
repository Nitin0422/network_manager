# frozen_string_literal: true

require "test_helper"

class FairLockTest < Minitest::Test
  def setup
    @lock = NetworkManager::FairLock.new
  end

  def test_returns_block_value
    assert_equal 42, @lock.synchronize { 42 }
  end

  def test_grants_lock_in_arrival_order
    order = Queue.new
    release = Queue.new
    holder = Thread.new { @lock.synchronize { release.pop } }
    sleep 0.05 until holder.status == "sleep"

    waiters = 5.times.map do |i|
      t = Thread.new { @lock.synchronize { order << i } }
      sleep 0.05 until t.status == "sleep" # queued in order 0..4
      t
    end
    release << :go
    [holder, *waiters].each(&:join)

    assert_equal [0, 1, 2, 3, 4], Array.new(5) { order.pop }
  end

  def test_is_reentrant_for_the_owning_thread
    assert_equal :inner, @lock.synchronize { @lock.synchronize { :inner } }
  end

  def test_releases_lock_when_block_raises
    assert_raises(RuntimeError) { @lock.synchronize { raise "boom" } }
    assert_equal :ok, Thread.new { @lock.synchronize { :ok } }.value
  end

  # The property that matters (see ADR 0001): a thread releasing the lock and
  # immediately asking again must not barge ahead of a thread already waiting.
  # Ruby's Mutex fails this, which let one thread starve others for 40 s in the
  # T3 spike.
  def test_releasing_thread_cannot_barge_ahead_of_a_waiter
    order = []
    waiter = nil
    @lock.synchronize do
      waiter = Thread.new { @lock.synchronize { order << :waiter } }
      sleep 0.01 until waiter.status == "sleep"
    end
    @lock.synchronize { order << :releaser }
    waiter.join

    assert_equal [:waiter, :releaser], order
  end
end
