# frozen_string_literal: true

require "test_helper"

class DBusObjectTest < Minitest::Test
  IFACE = "org.example.Thing"
  OTHER = "org.example.Other"
  PATH = "/org/example/Thing/1"

  class Thing < NetworkManager::DBusObject
    dbus_interface IFACE
    dbus_property :name, "Name"
    dbus_property(:size_kb, "Size") { |bytes| bytes / 1024 }
    dbus_property(:parent, "Parent") { |path| Thing.new(bus, path) unless path == "/" }
    dbus_property :color, "Color", interface: OTHER

    def rename(value) = write_property("Name", "s", value)

    def frobnicate(times) = call_method("Frobnicate", "u", times)
  end

  class SpecialThing < Thing; end

  def setup
    @bus = FakeBus.new
    @bus.add_object(PATH, IFACE, "Name" => "one", "Size" => 4096, "Parent" => "/org/example/Thing/0")
    @bus.add_object(PATH, OTHER, "Color" => "red")
    @thing = Thing.new(@bus, PATH)
  end

  def test_reads_property_from_bus
    assert_equal "one", @thing.name
    assert_equal [:get, PATH, IFACE, "Name"], @bus.calls.last
  end

  def test_transform_block_runs_in_proxy_context
    assert_equal 4, @thing.size_kb
    assert_equal Thing.new(@bus, "/org/example/Thing/0"), @thing.parent
  end

  def test_property_on_another_interface
    assert_equal "red", @thing.color
  end

  def test_interface_is_inherited
    assert_equal IFACE, SpecialThing.dbus_interface
    assert_equal IFACE, SpecialThing.new(@bus, PATH).dbus_interface
  end

  def test_reads_are_live_without_event_loop
    assert_equal "one", @thing.name
    @bus.change_silently(PATH, IFACE, "Name", "two")
    assert_equal "two", @thing.name
  end

  def test_live_cache_serves_reads_after_one_get_all
    @bus.property_cache.live = true
    @thing.name
    @thing.size_kb
    assert_equal 1, @bus.calls_of(:get_all).size
    assert_empty @bus.calls_of(:get)
  end

  def test_live_cache_follows_properties_changed
    @bus.property_cache.live = true
    @thing.name
    @bus.emit_properties_changed(PATH, IFACE, {"Name" => "renamed"})
    assert_equal "renamed", @thing.name
    assert_equal 1, @bus.calls_of(:get_all).size
  end

  def test_invalidated_property_falls_back_to_get
    @bus.property_cache.live = true
    @thing.name
    @bus.emit_properties_changed(PATH, IFACE, {}, ["Name"])
    assert_equal "one", @thing.name
    assert_equal [:get, PATH, IFACE, "Name"], @bus.calls.last
  end

  def test_refresh_drops_cached_values
    @bus.property_cache.live = true
    @thing.name
    @bus.change_silently(PATH, IFACE, "Name", "two")
    assert_equal "one", @thing.name
    assert_equal "two", @thing.refresh.name
  end

  def test_properties_returns_all_values
    assert_equal({"Name" => "one", "Size" => 4096, "Parent" => "/org/example/Thing/0"}, @thing.properties)
    assert_equal({"Color" => "red"}, @thing.properties(interface: OTHER))
  end

  def test_write_property_sends_signature_and_updates_cache
    @bus.property_cache.live = true
    @thing.name
    @thing.rename("new")
    assert_equal [:set, PATH, IFACE, "Name", "s", "new"], @bus.calls.last
    assert_equal "new", @thing.name
  end

  def test_call_method_uses_object_path_and_interface
    @bus.on_method(PATH, IFACE, "Frobnicate") { |times| [times * 2] }
    assert_equal [6], @thing.frobnicate(3)
    assert_equal [:call, PATH, IFACE, "Frobnicate", "u", 3], @bus.calls.last
  end

  def test_missing_property_raises_invalid_arguments
    @bus.add_object("/empty", IFACE, {})
    assert_raises(NetworkManager::InvalidArguments) { Thing.new(@bus, "/empty").name }
  end

  def test_missing_object_raises_not_found
    assert_raises(NetworkManager::NotFound) { Thing.new(@bus, "/nope").name }
  end

  def test_equality_and_hash_by_class_bus_and_path
    same = Thing.new(@bus, PATH)
    assert_equal @thing, same
    assert @thing.eql?(same)
    assert_equal @thing.hash, same.hash
    assert_equal 1, [@thing, same].uniq.size
    refute_equal @thing, SpecialThing.new(@bus, PATH)
    refute_equal @thing, Thing.new(@bus, "/org/example/Thing/2")
    refute_equal @thing, Thing.new(FakeBus.new, PATH)
  end

  def test_inspect_shows_class_and_path
    assert_equal "#<DBusObjectTest::Thing #{PATH}>", @thing.inspect
  end
end
