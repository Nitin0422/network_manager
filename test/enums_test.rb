# frozen_string_literal: true

require "test_helper"

class EnumsTest < Minitest::Test
  E = NetworkManager::Enums

  def test_maps_known_values_to_symbols
    assert_equal :connected_global, E.symbol(E::STATE, 70)
    assert_equal :portal, E.symbol(E::CONNECTIVITY, 2)
    assert_equal :activated, E.symbol(E::ACTIVE_CONNECTION_STATE, 2)
    assert_equal :auth, E.symbol(E::PERMISSION, "auth")
  end

  def test_unknown_values_are_returned_unchanged
    assert_equal 80, E.symbol(E::STATE, 80)
    assert_equal "maybe", E.symbol(E::PERMISSION, "maybe")
  end

  def test_flags_are_split_into_symbols
    assert_equal [], E.flags(E::CONNECTION_FLAGS, 0)
    assert_equal %i[unsaved volatile], E.flags(E::CONNECTION_FLAGS, 0x5)
  end

  def test_unknown_flags_are_returned_as_integers
    assert_equal [:external, 0x40], E.flags(E::CONNECTION_FLAGS, 0x48)
  end

  def test_tables_are_frozen
    [E::STATE, E::CONNECTIVITY, E::ACTIVE_CONNECTION_STATE, E::CONNECTION_FLAGS, E::PERMISSION].each { |t| assert_predicate t, :frozen? }
  end
end
