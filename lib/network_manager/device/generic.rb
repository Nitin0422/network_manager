# frozen_string_literal: true

module NetworkManager
  class Device
    # Any device type without a more specific class (dummy, bridge, tun...).
    # Use {Device#type} to tell them apart.
    class Generic < Device
    end
  end
end
