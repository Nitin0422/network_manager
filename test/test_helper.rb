# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "network_manager"

require "minitest/autorun"

Dir[File.join(__dir__, "support", "**", "*.rb")].sort.each { |f| require f }
