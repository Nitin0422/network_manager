# frozen_string_literal: true

module NetworkManager
  # Wi-Fi across all wireless devices. Obtained from {Client#wifi}.
  #
  #   nm.wifi.connect("Home", password: "hunter22").ip4_config.addresses
  class Wifi
    # A Wi-Fi network: the access points that share an SSID, strongest first.
    # A snapshot; get the current state with {Wifi#networks}.
    #
    # @!attribute [r] ssid
    #   @return [String] see {AccessPoint#ssid}
    # @!attribute [r] strength
    #   @return [Integer] signal quality of the strongest access point in percent
    # @!attribute [r] security
    #   @return [Symbol] of the strongest access point, see {AccessPoint#security}
    # @!attribute [r] access_points
    #   @return [Array<AccessPoint>]
    Network = Data.define(:ssid, :strength, :security, :access_points)

    # An access point that {#connect} may use, with the device that sees it.
    Target = Struct.new(:device, :access_point, :strength, :security)
    private_constant :Target

    # Security with a password that {#connect} can set up => key management.
    KEY_MANAGEMENT = {wpa: :wpa_psk, wpa2: :wpa_psk, wpa2_wpa3: :wpa_psk, wpa3: :sae}.freeze
    private_constant :KEY_MANAGEMENT

    # @api private
    # @param client [Client]
    def initialize(client)
      @client = client
    end

    # The networks in range as of the latest scan, strongest first. Hidden ones
    # are left out. NetworkManager scans from time to time; for current results,
    # call {Device::Wireless#scan} first.
    #
    #   nm.wifi.networks.each { |n| puts "#{n.ssid} #{n.strength}% #{n.security}" }
    #
    # @return [Array<Network>]
    def networks
      seen = devices.flat_map(&:access_points).filter_map { |access_point| read(access_point) }
      networks = seen.group_by(&:ssid).map do |ssid, same|
        same = same.sort_by { |entry| -entry.strength }
        Network.new(ssid: ssid, strength: same.first.strength, security: same.first.security,
          access_points: same.flat_map(&:access_points))
      end
      networks.sort_by { |network| -network.strength }
    end

    # @return [Boolean] see {Client#wireless_enabled?}
    def enabled?
      @client.wireless_enabled?
    end

    # @param enabled [Boolean] see {Client#wireless_enabled=}
    def enabled=(enabled)
      @client.wireless_enabled = enabled
    end

    # Joins a Wi-Fi network. A saved profile for it is used if there is one;
    # otherwise one is created, which NetworkManager will use automatically from
    # then on. If the network hasn't been seen yet, this scans first, which can
    # take some 10 seconds.
    #
    # If joining fails, nothing is left behind: a new profile is deleted, and a
    # saved one gets its old password back. This isn't possible with
    # +wait: false+, because the result isn't known.
    #
    # @param ssid [String]
    # @param password [String, Secret, nil] needed for new networks unless they
    #   are open. For a saved profile, it replaces the saved password.
    # @param device [Device::Wireless, nil] by default the one that receives
    #   the network best. A new profile is only used on a device given here.
    # @param hidden [Boolean] the network doesn't announce its name
    # @param wait [Boolean] wait until the connection is up
    # @param timeout [Numeric, nil] seconds to wait for that, not counting the
    #   scan; nil waits forever
    # @param settings [Hash] more settings in case a new profile is created, as
    #   for {Settings#add}, e.g. <tt>connection: {autoconnect: false}</tt>
    # @return [ActiveConnection]
    # @raise [NotFound] no such network in range, or no Wi-Fi device
    # @raise [ActivationFailed] with the reason +:no_secrets+ if the password is
    #   missing or probably wrong (a very weak signal can look the same). This
    #   takes about 5 seconds to find out, but 25 with WPA3 or when trying again
    #   at once, because the system blocks the network for a while.
    # @raise [ArgumentError] a password was given but the network is open. It may
    #   be an imitation of the one you expect.
    # @raise [InvalidSettings] e.g. the password is too short
    # @raise [NotSupported] the network needs a saved profile (+:enterprise+, +:wep+)
    # @raise [InvalidState] Wi-Fi is turned off
    # @raise [Timeout]
    # @raise [PermissionDenied]
    def connect(ssid, password: nil, device: nil, hidden: false, wait: true, timeout: 45, **settings)
      target = locate(ssid, usable_devices(device), password, hidden)
      if password && %i[open owe].include?(target.security)
        raise ArgumentError, "a password was given, but the network #{ssid.inspect} doesn't use one"
      end

      profile = saved_profile(target.device, ssid)
      if profile
        join_saved(target, profile, password, wait, timeout)
      else
        settings[:interface_name] ||= device.interface if device
        join_new(target, new_profile(ssid, target.security, password, hidden, settings), wait, timeout)
      end
    end

    # Disconnects from Wi-Fi. The device doesn't connect automatically again
    # until a connection is activated on it. Does nothing if not connected.
    # @param device [Device::Wireless, nil] nil disconnects all Wi-Fi devices
    # @return [void]
    # @raise [PermissionDenied]
    def disconnect(device: nil)
      (device ? [device] : devices).each do |wireless|
        wireless.disconnect
      rescue InvalidState
        nil # not connected
      end
      nil
    end

    private

    def devices
      @client.devices.grep(Device::Wireless)
    end

    def usable_devices(device)
      raise ArgumentError, "device must be a Wi-Fi device, got #{device.inspect}" unless device.nil? || device.is_a?(Device::Wireless)

      found = device ? [device] : devices.select(&:managed?)
      raise NotFound, "there is no Wi-Fi device" if found.empty?

      usable = found.reject { |wireless| %i[unmanaged unavailable].include?(wireless.state) }
      raise InvalidState, "no Wi-Fi device is ready (is Wi-Fi turned off?)" if usable.empty?

      usable
    end

    # @return [Target]
    def locate(ssid, devices, password, hidden)
      target = best_target(ssid, devices, password)
      return target if target

      devices.each do |device|
        device.scan(ssids: hidden ? [ssid] : [])
        target = best_target(ssid, [device], password)
        return target if target
      end
      raise NotFound, "no Wi-Fi network #{ssid.inspect} in range"
    end

    # The strongest access point, but with a password, secured ones first.
    def best_target(ssid, devices, password)
      targets = devices.flat_map do |device|
        device.access_points.filter_map do |access_point|
          seen = read(access_point)
          Target.new(device, access_point, seen.strength, seen.security) if seen && same_ssid?(seen.ssid, ssid)
        end
      end
      targets.max_by { |target| [(password && target.security != :open) ? 1 : 0, target.strength] }
    end

    def same_ssid?(one, other)
      !one.nil? && one.b == other.b
    end

    # The most recently used profile for the network. NetworkManager only lists
    # those that suit the device and the security of the networks in range.
    def saved_profile(device, ssid)
      matching = device.available_connections.filter_map do |connection|
        settings = connection.settings
        [connection, settings.dig(:connection, :timestamp) || 0] if same_ssid?(settings.dig(:wifi, :ssid), ssid)
      rescue NotFound
        nil # deleted meanwhile
      end
      matching.max_by(&:last)&.first
    end

    def new_profile(ssid, security, password, hidden, settings)
      id = ssid.dup.force_encoding(Encoding::UTF_8).scrub
      given = {wifi: {ssid: ssid, hidden: hidden || nil}, wifi_security: security_settings(ssid, security, password)}
      ProfileBuilder.build(type: :wifi, id: id, **ProfileBuilder.merge(given.compact, settings.except(:interface_name)),
        **settings.slice(:interface_name))
    end

    def security_settings(ssid, security, password)
      case security
      when :open then nil
      when :owe then {key_mgmt: :owe}
      when *KEY_MANAGEMENT.keys
        raise ActivationFailed.new("#{ssid.inspect} needs a password", reason: :no_secrets) unless password

        check_length(password) unless security == :wpa3
        {key_mgmt: KEY_MANAGEMENT.fetch(security), psk: password}
      else
        raise NotSupported, "#{ssid.inspect} uses #{security} security; create a profile for it with Settings#add first"
      end
    end

    # AddAndActivateConnection accepts invalid passwords, and then NetworkManager
    # waits for a better one.
    def check_length(password)
      text = password.is_a?(Secret) ? password.reveal : password.to_s
      return if text.bytesize.between?(8, 63) || text.match?(/\A\h{64}\z/)

      raise InvalidSettings, "802-11-wireless-security.psk: a WPA password has 8 to 63 characters"
    end

    def join_new(target, profile, wait, timeout)
      added = nil
      joined = false
      active = activate(target, wait, timeout) do
        added, path = bus.call(Client::PATH, Client.dbus_interface, "AddAndActivateConnection", "a{sa{sv}}oo",
          SettingsCodec.encode(profile), target.device.path, target.access_point.path)
        ActiveConnection.new(bus, path)
      end
      joined = true
      active
    ensure
      quietly { Connection.new(bus, added).delete } if added && !joined
    end

    def join_saved(target, profile, password, wait, timeout)
      old_password = replace_password(profile, password) if password
      joined = false
      active = nil
      result = activate(target, wait, timeout) { active = @client.activate(profile, device: target.device) }
      joined = true
      result
    ensure
      unless joined
        quietly { active.deactivate } if active
        quietly { profile.update(wifi_security: {psk: old_password}) } if old_password
      end
    end

    # @return [Secret, nil] the old password, if it was known and is different
    def replace_password(profile, password)
      old = profile.secrets(:wifi_security)[:psk]
      new = password.is_a?(Secret) ? password : Secret.new(password)
      return if old == new

      profile.update(wifi_security: {psk: new})
      old
    end

    # Yields to start the activation, and waits for the result if asked to.
    def activate(target, wait, timeout)
      return yield unless wait

      ActivationWaiter.open(bus) do |waiter|
        waiter.wait(yield, timeout: timeout, device: target.device, fail_on_rejected_secrets: true)
      end
    rescue ActivationFailed => e
      raise unless e.reason == :ssid_not_found && target.security == :wpa3 && in_range?(target)

      # That's how NetworkManager reports a wrong WPA3 password.
      raise ActivationFailed.new("#{e.message}, but it is in range, so the password is probably wrong", reason: :no_secrets)
    end

    def in_range?(target)
      target.device.access_points.include?(target.access_point)
    end

    # Cleaning up must not hide the error that made it necessary.
    def quietly
      yield
    rescue Error
      nil
    end

    def bus
      @client.bus
    end

    # One access point as a Network; nil if it is hidden or gone.
    def read(access_point)
      ssid = access_point.ssid or return
      Network.new(ssid: ssid, strength: access_point.strength, security: access_point.security, access_points: [access_point])
    rescue NotFound
      nil
    end
  end
end
