# frozen_string_literal: true

require "test_helper"

class SecretTest < Minitest::Test
  def setup
    @secret = NetworkManager::Secret.new("hunter22")
  end

  def test_reveal_returns_value
    assert_equal "hunter22", @secret.reveal
  end

  def test_never_shows_value_in_strings
    refute_includes @secret.inspect, "hunter22"
    refute_includes @secret.to_s, "hunter22"
    refute_includes "psk=#{@secret}", "hunter22"
    refute_includes({psk: @secret}.inspect, "hunter22")
    refute_includes [@secret].to_s, "hunter22"
  end

  def test_equality_by_value
    assert_equal NetworkManager::Secret.new("hunter22"), @secret
    refute_equal NetworkManager::Secret.new("other"), @secret
    refute_equal "hunter22", @secret
    assert_equal NetworkManager::Secret.new("hunter22").hash, @secret.hash
  end

  def test_is_frozen
    assert_predicate @secret, :frozen?
    assert_predicate @secret.reveal, :frozen?
  end
end
