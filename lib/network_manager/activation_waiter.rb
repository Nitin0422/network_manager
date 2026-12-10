# frozen_string_literal: true

module NetworkManager
  # Waits until an active connection is up or has failed, and finds out why it
  # failed. Used by {ActiveConnection#wait_until_activated} and {Client#activate}.
  #
  # It reads signals from a connection of its own on the calling thread, so it
  # doesn't matter whether the event loop is running, and waiting works in
  # event callbacks too. Values are read straight from D-Bus, not from the
  # property cache, which another thread may not have updated yet.
  #
  # @api private
  class ActivationWaiter
    # How long to wait for the IP configuration after activation, in seconds.
    IP_CONFIG_GRACE = 2

    # How long to wait for the reason of a failure that has already happened.
    REASON_GRACE = 0.2

    # Reasons of active connections that say nothing about the cause. The
    # device knows more: it reports e.g. :no_secrets where the active
    # connection only has :device_disconnected.
    VAGUE_REASONS = [nil, :unknown, :none, :device_disconnected].freeze

    ACTIVE = ActiveConnection.dbus_interface
    DEVICE = Device.dbus_interface

    # Yields a waiter that records everything from now on. To learn why an
    # activation failed, open the waiter before starting it.
    def self.open(bus)
      waiter = new(bus)
      yield waiter
    ensure
      waiter&.close
    end

    def initialize(bus)
      @bus = bus
      @signals = bus.open_signals
      @active_states = {} # path => [state, reason]
      @device_states = {} # path => state
      @device_reasons = {} # path => reason of the latest failure or other cause
      @rejected_secrets = {} # path => true
    end

    def close
      @signals.close
    end

    # @param active [ActiveConnection]
    # @param timeout [Numeric, nil] seconds; nil waits forever
    # @param device [Device, nil] the device in use, if known
    # @param fail_on_rejected_secrets [Boolean] NetworkManager doesn't give up
    #   when a Wi-Fi password is wrong: it asks for another one and tries again.
    #   With true, that counts as a failure with the reason +:no_secrets+.
    # @return [ActiveConnection] +active+
    # @raise [ActivationFailed, Timeout, DaemonUnavailable]
    def wait(active, timeout:, device: nil, fail_on_rejected_secrets: false)
      deadline = now + timeout if timeout
      name = read(active, "Id") || "connection"
      devices = device ? [device.path] : (read(active, "Devices") || [])
      state = Enums.symbol(Enums::ACTIVE_CONNECTION_STATE, read(active, "State") || 4)

      until state == :activated
        fail_activation(active, name, devices) if state == :deactivated
        if fail_on_rejected_secrets && devices.any? { |path| @rejected_secrets[path] }
          raise ActivationFailed.new("#{name.inspect} could not be activated: the password is probably wrong", reason: :no_secrets)
        end
        raise Timeout, timeout_message(name, timeout, devices) if deadline && now >= deadline

        receive(deadline)
        state = @active_states.fetch(active.path, [state]).first
      end
      wait_for_ip_config(active, name, devices, [deadline, now + IP_CONFIG_GRACE].compact.min)
      forget_cached(active, devices)
      active
    end

    private

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    # Waits for signals until the deadline and records them.
    def receive(deadline)
      remaining = [deadline - now, 0].max if deadline
      return unless IO.select([@signals.io], nil, nil, remaining)

      @signals.read_events.each { |event| record(event) }
    end

    def record(event)
      case [event.interface, event.member]
      when [ACTIVE, "StateChanged"]
        state, reason = event.params
        @active_states[event.path] = [Enums.symbol(Enums::ACTIVE_CONNECTION_STATE, state),
          Enums.symbol(Enums::ACTIVE_CONNECTION_STATE_REASON, reason)]
      when [DEVICE, "StateChanged"]
        state, _, reason = event.params
        reason = Enums.symbol(Enums::DEVICE_STATE_REASON, reason)
        @device_states[event.path] = Enums.symbol(Enums::DEVICE_STATE, state)
        return if %i[none unknown].include?(reason)

        @device_reasons[event.path] = reason
        # Asking for secrets is normal at first, and then has no reason.
        @rejected_secrets[event.path] = true if @device_states[event.path] == :need_auth
      when [Bus::DBUS_SERVICE, SignalBus::OWNER_CHANGED]
        raise DaemonUnavailable, "NetworkManager quit while activating the connection"
      end
    end

    def fail_activation(active, name, devices)
      grace = now + REASON_GRACE
      receive(grace) until deactivation(active) || now >= grace

      reason = deactivation(active)&.last
      reason = devices.filter_map { |path| @device_reasons[path] }.first || reason if VAGUE_REASONS.include?(reason)
      raise ActivationFailed.new("#{name.inspect} could not be activated: #{reason || "unknown reason"}", reason: reason)
    end

    def deactivation(active)
      event = @active_states[active.path]
      event if event&.first == :deactivated
    end

    def timeout_message(name, timeout, devices)
      state = devices.filter_map { |path| @device_states[path] }.first
      "#{name.inspect} was not activated within #{timeout} s#{" (device state: #{state})" if state}"
    end

    # NetworkManager publishes addresses shortly after the state change. Being
    # without them is no failure, so this gives up silently at the deadline.
    def wait_for_ip_config(active, name, devices, deadline)
      methods = ip_methods(active)
      until ip_config_published?(active, methods) || now >= deadline
        receive(deadline)
        fail_activation(active, name, devices) if deactivation(active)
      end
    end

    # IP methods of the profile that should result in addresses.
    def ip_methods(active)
      path = read(active, "Connection")
      return {} if path.nil? || path == "/"

      settings = Connection.new(@bus, path).settings
      {"Ip4Config" => :ipv4, "Ip6Config" => :ipv6}
        .transform_values { |family| settings.dig(family, :method) }
        .reject { |_, method| [nil, :disabled, :ignore].include?(method) }
    rescue Error
      {} # e.g. the profile isn't visible to this user
    end

    # Static addresses must all be there. With automatic ones, one family is
    # enough: the other may never get an address.
    def ip_config_published?(active, methods)
      return true if methods.empty?

      published = methods.keys.select { |property| addresses?(active, property) }
      static = methods.select { |_, method| method == :manual }.keys
      published.any? && (static - published).empty?
    end

    def addresses?(active, property)
      path = read(active, property)
      return false if path.nil? || path == "/"

      klass = (property == "Ip4Config") ? IPConfig::IPv4 : IPConfig::IPv6
      read(klass.new(@bus, path), "AddressData")&.any?
    end

    # The caller's next reads must not return older values than seen here.
    def forget_cached(active, devices)
      configs = [read(active, "Ip4Config"), read(active, "Ip6Config")].compact
      [active.path, *devices, *configs].each { |path| @bus.property_cache.invalidate(path) }
    end

    # @return [Object, nil] nil if the object doesn't exist any more
    def read(object, property)
      @bus.get_property(object.path, object.dbus_interface, property)
    rescue NotFound
      nil
    end
  end
end
