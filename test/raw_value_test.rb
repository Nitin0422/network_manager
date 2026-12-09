# frozen_string_literal: true

require "test_helper"

class RawValueTest < Minitest::Test
  def test_keeps_signature_and_value
    raw = NetworkManager::RawValue.new("au", [1, 2])
    assert_equal "au", raw.signature
    assert_equal [1, 2], raw.value
    assert_equal "au", raw.variant.member_type.to_s
  end

  def test_from_variant_keeps_exact_type
    raw = NetworkManager::RawValue.from_variant(DBus::Data::Variant.new(7, member_type: "t"))
    assert_equal "t", raw.signature
    assert_equal 7, raw.value
  end

  def test_equality_includes_signature
    assert_equal NetworkManager::RawValue.new("u", 1), NetworkManager::RawValue.new("u", 1)
    refute_equal NetworkManager::RawValue.new("u", 1), NetworkManager::RawValue.new("i", 1)
  end

  def test_inspect_shows_type_and_value
    assert_equal "#<NetworkManager::RawValue as [\"x\"]>", NetworkManager::RawValue.new("as", ["x"]).inspect
  end

  def test_secret_values_are_redacted
    raw = NetworkManager::RawValue.new("s", "pa55", secret: true)
    assert_predicate raw, :secret?
    refute_includes raw.inspect, "pa55"
    assert_equal "pa55", raw.value
  end
end
