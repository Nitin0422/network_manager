# frozen_string_literal: true

module NetworkManager
  # A Wi-Fi access point seen by a {Device::Wireless}. One network (SSID) can
  # have many; {Wifi#networks} groups them.
  #
  # Access points come and go: reading one that NetworkManager doesn't see any
  # more raises {NotFound}.
  class AccessPoint < DBusObject
    # Bits of the WpaFlags and RsnFlags properties (NM80211ApSecurityFlags).
    PSK = 0x100
    ENTERPRISE = 0x200 | 0x2000 # 802.1X, and WPA3-Enterprise with 192 bits
    SAE = 0x400
    OWE = 0x800
    # Bit of the Flags property (NM80211ApFlags): some encryption is required.
    PRIVACY = 0x1
    private_constant :PSK, :ENTERPRISE, :SAE, :OWE, :PRIVACY

    # Frequency ranges of the Wi-Fi bands, in MHz.
    BANDS = {
      (2400..2500) => :"2.4ghz",
      (4900..5924) => :"5ghz",
      (5925..7125) => :"6ghz"
    }.freeze
    private_constant :BANDS

    dbus_interface "org.freedesktop.NetworkManager.AccessPoint"

    # @!method ssid
    #   @return [String, nil] the network's name; nil when it is hidden. SSIDs
    #     are bytes and nearly always UTF-8. Any other is returned unchanged with
    #     binary encoding, so +ssid.bytes+ are always the original bytes.
    dbus_property(:ssid, "Ssid") { |bytes| SettingsTypes.ssid_decode(bytes) unless bytes.empty? }

    # @!method bssid
    #   @return [String] the access point's MAC address
    dbus_property :bssid, "HwAddress"

    # @!method strength
    #   @return [Integer] signal quality in percent
    dbus_property :strength, "Strength"

    # @!method frequency
    #   @return [Integer] channel frequency in MHz
    dbus_property :frequency, "Frequency"

    # @!method max_bitrate
    #   @return [Integer] maximum bit rate in kb/s
    dbus_property :max_bitrate, "MaxBitrate"

    # @!method mode
    #   @return [Symbol, Integer] e.g. +:infrastructure+ (see {Enums::WIFI_MODE})
    dbus_property(:mode, "Mode") { |value| Enums.symbol(Enums::WIFI_MODE, value) }

    # @return [Symbol, nil] +:"2.4ghz"+, +:"5ghz"+ or +:"6ghz"+; nil for other frequencies
    def band
      value = frequency
      BANDS.find { |range, _| range.cover?(value) }&.last
    end

    # How the access point is secured:
    # - +:open+: not at all
    # - +:owe+: encrypted, but without a password (Enhanced Open)
    # - +:wep+, +:wpa+: with outdated methods
    # - +:wpa2+, +:wpa3+, +:wpa2_wpa3+ (both are accepted): with a password
    # - +:enterprise+: with personal credentials or certificates (802.1X)
    # @return [Symbol]
    def security
      values = properties
      wpa, rsn, flags = values.fetch("WpaFlags"), values.fetch("RsnFlags"), values.fetch("Flags")
      if rsn.anybits?(SAE)
        rsn.anybits?(PSK) ? :wpa2_wpa3 : :wpa3
      elsif rsn.anybits?(PSK) then :wpa2
      elsif wpa.anybits?(PSK) then :wpa
      elsif (wpa | rsn).anybits?(ENTERPRISE) then :enterprise
      elsif rsn.anybits?(OWE) then :owe
      elsif flags.anybits?(PRIVACY) then :wep
      else :open
      end
    end
  end
end
