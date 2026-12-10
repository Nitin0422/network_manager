# frozen_string_literal: true

require "test_helper"

class PropertyCacheTest < Minitest::Test
  PATH = "/org/freedesktop/NetworkManager/Devices/1"
  IFACE = "org.freedesktop.NetworkManager.Device"

  def setup
    @cache = NetworkManager::PropertyCache.new
    @loads = 0
  end

  def load
    @cache.fetch(PATH, IFACE) do
      @loads += 1
      {"State" => 100, "Interface" => "eth0"}
    end
  end

  def test_not_live_by_default_and_always_loads
    refute_predicate @cache, :live?
    2.times { load }
    assert_equal 2, @loads
  end

  def test_live_cache_loads_once
    @cache.live = true
    2.times { load }
    assert_equal 1, @loads
  end

  def test_fetch_returns_copies
    @cache.live = true
    load["State"] = 0
    assert_equal 100, load["State"]
  end

  def test_update_merges_changed_and_drops_invalidated
    @cache.live = true
    load
    @cache.update(PATH, IFACE, {"State" => 30}, ["Interface"])
    assert_equal({"State" => 30}, load)
    assert_equal 1, @loads
  end

  def test_update_for_uncached_entry_is_ignored
    @cache.live = true
    @cache.update(PATH, IFACE, {"State" => 30})
    assert_equal 100, load["State"]
  end

  def test_update_during_load_prevents_caching_stale_data
    @cache.live = true
    @cache.fetch(PATH, IFACE) do
      @cache.update(PATH, IFACE, {"State" => 30}) # signal arrives mid-GetAll
      {"State" => 100}
    end
    assert_equal 100, load["State"], "stale result must not have been cached; reloaded instead"
    assert_equal 1, @loads
  end

  def test_invalidate_path_forces_reload
    @cache.live = true
    load
    @cache.invalidate(PATH)
    load
    assert_equal 2, @loads
  end

  def test_invalidate_during_load_prevents_caching_stale_data
    [PATH, nil].each do |path|
      @cache.live = true
      @cache.fetch(PATH, IFACE) do
        @cache.invalidate(path) # object removed or NetworkManager restarted mid-GetAll
        {"State" => 1}
      end
      assert_equal 100, load["State"]
      @cache.live = false
    end
  end

  def test_invalidate_path_keeps_other_objects
    @cache.live = true
    load
    @cache.invalidate("/other")
    load
    assert_equal 1, @loads
  end

  def test_suspended_cache_loads_but_keeps_its_entries
    @cache.live = true
    load
    @cache.suspend do
      refute_predicate @cache, :live?
      load
      @cache.update(PATH, IFACE, {"State" => 30})
    end
    assert_equal 2, @loads
    assert_equal 30, load["State"]
    assert_equal 2, @loads
  end

  def test_turning_off_clears_entries
    @cache.live = true
    load
    @cache.live = false
    @cache.live = true
    load
    assert_equal 2, @loads
  end
end
