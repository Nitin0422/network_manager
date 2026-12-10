# frozen_string_literal: true

module NetworkManager
  class Device
    # A Wi-Fi device.
    class Wireless < Device
      # D-Bus interface with the Wi-Fi-specific properties.
      WIRELESS = "org.freedesktop.NetworkManager.Device.Wireless"

      # NetworkManager announces the end of a scan before it updates the access
      # points. They are complete when nothing has changed for SETTLE_QUIET
      # seconds, or at the latest after SETTLE_LIMIT.
      SETTLE_QUIET = 0.2
      SETTLE_LIMIT = 1
      private_constant :SETTLE_QUIET, :SETTLE_LIMIT

      # @!method mode
      #   @return [Symbol, Integer] e.g. +:infrastructure+, +:ap+ (see {Enums::WIFI_MODE})
      dbus_property(:mode, "Mode", interface: WIRELESS) { |value| Enums.symbol(Enums::WIFI_MODE, value) }

      # @!method bitrate
      #   @return [Integer] current bit rate in kb/s
      dbus_property :bitrate, "Bitrate", interface: WIRELESS

      # @!method permanent_hw_address
      #   @return [String] factory MAC address
      dbus_property :permanent_hw_address, "PermHwAddress", interface: WIRELESS

      # @!method access_points
      #   @return [Array<AccessPoint>] access points seen in the latest scans,
      #     including hidden ones
      dbus_property(:access_points, "AccessPoints", interface: WIRELESS) do |paths|
        paths.map { |path| AccessPoint.new(bus, path) }
      end

      # @!method active_access_point
      #   @return [AccessPoint, nil] the access point the device is connected to
      dbus_property(:active_access_point, "ActiveAccessPoint", interface: WIRELESS) do |path|
        AccessPoint.new(bus, path) unless path == "/"
      end

      CLASS_BY_TYPE[:wifi] = self

      # Asks NetworkManager to scan for access points and returns at once. If it
      # is already scanning, no other scan is started.
      # @param ssids [Array<String>] also ask for these networks by name, which
      #   hidden ones need to show up
      # @return [void]
      # @raise [InvalidState] scanning isn't possible now, e.g. Wi-Fi is turned off
      # @raise [PermissionDenied]
      def request_scan(ssids: [])
        options = {}
        unless ssids.empty?
          options["ssids"] = SettingsTypes.variant("aay", ssids.map { |ssid| SettingsTypes.ssid_encode("ssids", ssid) })
        end
        call_method("RequestScan", "a{sv}", options, interface: WIRELESS)
        nil
      end

      # Scans and waits for the result, which can take some 10 seconds. Works
      # whether or not the event loop is running.
      # @param ssids (see #request_scan)
      # @param timeout [Numeric] seconds
      # @return [Array<AccessPoint>] same as {#access_points}
      # @raise [Timeout]
      # @raise (see #request_scan)
      def scan(ssids: [], timeout: 15)
        signals = bus.open_signals
        request_scan(ssids: ssids)
        unless wait_for_signal(signals, timeout) { |event| scan_finished?(event) }
          raise Timeout, "#{interface} did not finish scanning within #{timeout} s"
        end

        settle(signals)
        refresh # the event loop may not have updated the cache yet
        access_points
      ensure
        signals&.close
      end

      private

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      # @return [Boolean] whether the block returned true for a signal in time
      def wait_for_signal(signals, timeout, &block)
        deadline = now + timeout
        while (remaining = deadline - now) > 0
          next unless IO.select([signals.io], nil, nil, remaining)
          return true if signals.read_events.any?(&block)
        end
        false
      end

      def scan_finished?(event)
        event.path == path && event.member == "PropertiesChanged" &&
          event.params.first == WIRELESS && event.params[1].key?("LastScan")
      end

      def settle(signals)
        limit = now + SETTLE_LIMIT
        while now < limit
          changed = wait_for_signal(signals, SETTLE_QUIET) do |event|
            event.path == path || event.path.start_with?("/org/freedesktop/NetworkManager/AccessPoint/")
          end
          break unless changed
        end
      end
    end
  end
end
