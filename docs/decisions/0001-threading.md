# ADR 0001: Threading model for D-Bus calls and signals

- Status: **Accepted** (2026-12-09)
- Task: T3 (spike) · Affects: T4 (`Bus`, `DBusObject`), T11 (event loop), T12 (subscriptions)
- Evidence: `spikes/threading.rb` (ruby-dbus 0.25.0, NetworkManager 1.46.0, Ruby 3.4.2)

## Context

The gem must let users call the API (method calls and property reads) from any
thread while an event loop receives NetworkManager signals, either blocking
(`client.run`) or in a managed background thread (`client.run_in_background`).
Signal callbacks must also be able to call the API.

ruby-dbus 0.25 has a synchronous call path (`Connection#send_sync`). It reads the
socket under the `MessageQueue` mutex through `MessageQueue#pop`. Its event loop,
`DBus::Main#run`, reads the same socket **without** that mutex
(`buffer_from_socket_nonblock`). The library itself notes:
`# FIXME: this is not enough, the R/W test deadlocks on shared connections`
(`message_queue.rb`, `pop`).

## Options tested

| Option | Description |
|---|---|
| A. Shared connection | One connection; `DBus::Main` in a background thread; calls from other threads |
| B. Split connections | A **signal connection** owned exclusively by our own loop thread, plus a separate **call connection** for all method calls and property reads, serialised by a lock |
| B + fair lock | B, with a FIFO ticket lock in place of Ruby's `Mutex` |

Load: 4 caller threads doing `Properties.Get` in a tight loop. At the same time,
a generator thread adds and deletes an `nmrb-test-spike` profile through `nmcli`,
producing `Settings.NewConnection` / `ConnectionRemoved` signals. The signal
callback itself calls the API. 5 seconds into the run, a subscription is added
while the loop is running.

## Results

| Run | Duration | Outcome |
|---|---|---|
| A. Shared | 20–30 s, 2 runs | **Deadlocked on the first call** (proxy introspection), both runs. The loop thread consumed the method reply; `send_sync` then blocks in `pop` forever. |
| Baseline (calls only, no loop) with `Mutex` | 40 s | No D-Bus stalls, but one thread **waited 40 s for the lock** (starved for the whole run). |
| Baseline with fair lock | 40 s | Max lock wait 712 ms; no starvation. |
| B + `Mutex` | 150 s | 0 missed signals; misleading "timeouts" that the baseline later traced to lock starvation. |
| **B + fair lock** | **150 s** | 7315 calls, **0 deadlocks**, **0 missed signals** (108/108 added, 108/108 removed), 108/108 callbacks calling the API succeeded, 209 signals via the mid-run subscription, max lock wait 732 ms, `stop` → thread joined in 0 ms. |

In every mode, about 1% of calls take ~650–760 ms. The baseline (no loop, no
second connection) shows the same, so this is NetworkManager being briefly busy
while it writes profiles, not a threading effect.

## Decision

Use **option B with a fair lock**:

1. **Call connection.** All method calls and property reads go through one
   dedicated connection (`DBus::ASystemBus.new`, not the `SystemBus.instance`
   singleton, so we never share a socket with user code), serialised by a FIFO
   ticket lock. The event loop never reads from this connection.
2. **Signal connection.** A second dedicated connection is owned exclusively by
   the gem's own event loop. This is a small replacement for `DBus::Main`:
   `IO.select` on the bus socket plus a self-pipe, so the loop can be woken to
   stop or to run commands.
3. **Subscriptions** (`AddMatch` / `RemoveMatch`) are executed **on the loop
   thread** via a command queue when a background loop is running, and directly
   when no loop is running.
4. **Callbacks run on the loop thread.** They may call the API freely because
   calls use the other connection. Exceptions in callbacks are caught (T11).
5. **Property cache** (AD2) is only trusted while a loop is running and
   delivering `PropertiesChanged`. Otherwise reads go to the call connection.

## Consequences

- Two D-Bus connections per `Client`. This is cheap, and well within bus
  defaults.
- ruby-dbus `DBus::Main`, `ProxyObjectInterface#on_signal` and
  `SystemBus.instance` are **not** used for gem internals.
- We depend on ruby-dbus internals that `DBus::Main` also uses:
  `message_queue.socket`, `buffer_from_socket_nonblock`,
  `message_from_buffer_nonblock` and `Connection#process`. Pin `ruby-dbus ~> 0.25`
  and cover the loop with integration tests (T11).
- With the fair lock, calls from many threads take turns. A single slow
  NetworkManager call (~0.7 s) delays the callers queued behind it. This is
  documented as expected behaviour.

## Follow-ups

- T11/T12: integration tests must cover subscribing and unsubscribing while the
  background loop runs. In the one B + `Mutex` run, the mid-run subscription
  recorded no signals. The cause was not investigated, and the final run worked.
- Re-run `spikes/threading.rb split 150` with `FAIR=1` after upgrading ruby-dbus.

## How to reproduce

Needs the integration harness (`sudo bin/setup-integration`).

```sh
bundle exec ruby spikes/threading.rb shared 20           # expect a hang (kill it)
bundle exec ruby spikes/threading.rb baseline 40          # Mutex starvation
FAIR=1 bundle exec ruby spikes/threading.rb baseline 40
FAIR=1 bundle exec ruby spikes/threading.rb split 150     # chosen design
```

## Addendum: implementation (T11, 2026-12-10)

The event loop (`EventLoop`, `SignalBus`) follows this decision with these changes:

- **One subscription instead of many (replaces decision 3).** The signal
  connection subscribes to every signal NetworkManager sends, before the loop
  starts. The property cache needs most of them anyway. Subscribing in Ruby never
  touches the connection, so no command queue is needed, and the unexplained lost
  mid-run subscription from the spike can't occur.
- **The signal connection only exists while the loop runs.** Otherwise unread
  signals would pile up in the bus daemon. Events that happen while no loop is
  running are not delivered later.
- **Senders are checked.** Any local process may send a signal directly to our
  connection, so only NetworkManager's current bus name is accepted.
- **Reads bypass the cache while callbacks run**, because the thread that updates
  the cache is busy. Cached data is dropped when an object is removed or
  NetworkManager restarts.
- **`stop` uses no `Mutex`**, so it works in a signal trap.
