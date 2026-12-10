# frozen_string_literal: true

require "test_helper"

# Keeps the documentation in step with the code.
class DocsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_settings_reference_is_complete
    sections = File.read("#{ROOT}/docs/SETTINGS.md").split(/^## /).to_h { |text| text.split("\n", 2) }
    NetworkManager::SettingsSchema::SETTINGS.each do |setting|
      section = sections.fetch("`#{setting.ruby_name.inspect}`")
      assert_includes section, "`#{setting.dbus_name}`"
      documented = section.scan(/^\| `:(\w+)` \|/).flatten.map(&:to_sym)
      assert_equal setting.properties.keys, documented, setting.ruby_name
    end
  end

  def test_code_in_the_documentation_is_valid_ruby
    verbose, $VERBOSE = $VERBOSE, nil # example lines like `nm.version # => "1.46.0"` cause warnings
    %w[README.md docs/SETTINGS.md].each do |file|
      File.read("#{ROOT}/#{file}").scan(/^```ruby\n(.*?)^```/m).flatten.each do |code|
        RubyVM::InstructionSequence.compile(code, file)
      rescue SyntaxError => e
        flunk "#{file}: #{e.message}\n#{code}"
      end
    end
  ensure
    $VERBOSE = verbose
  end

  def test_events_in_the_readme_exist
    table = File.read("#{ROOT}/README.md")[/^\| Object \| Events \|\n.*?\n\n/m]
    documented = table.scan(/`:(\w+)`/).flatten.map(&:to_sym).uniq
    classes = [NetworkManager::Client, NetworkManager::Device, NetworkManager::Settings,
      NetworkManager::Connection, NetworkManager::ActiveConnection]
    assert_equal classes.flat_map { |klass| klass.dbus_events.keys }.uniq.sort, documented.sort
  end
end
