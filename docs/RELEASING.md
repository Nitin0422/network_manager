# Releasing

Releases are made by hand. A version published to RubyGems can't be replaced, only
yanked, so go through the whole list.

## 1. Prepare

- [ ] Set the version in `lib/network_manager/version.rb`
- [ ] Complete the section in `CHANGELOG.md` and replace "Unreleased" with today's date
- [ ] Check that the README is still right, e.g. "Not supported yet"

## 2. Test

- [ ] `bundle exec rake` (linter and unit tests)
- [ ] `bundle exec rake test:integration` (setup: [TESTING.md](TESTING.md))
- [ ] `NM_DESTRUCTIVE=1 bundle exec rake test:integration`. This turns Wi-Fi and all
      networking off for a moment.
- [ ] `bundle exec ruby -Ilib examples/wifi_connect.rb "Your network"` with real Wi-Fi
- [ ] `bundle exec yard stats --list-undoc` lists nothing
- [ ] Unit tests with the oldest supported Ruby, in a copy so that `Gemfile.lock` stays
      as it is:

  ```sh
  dir=$(mktemp -d) && git archive HEAD | tar -x -C "$dir" && cd "$dir"
  export RBENV_VERSION=3.2.2 BUNDLE_PATH="$dir/bundle"
  bundle install && bundle exec rake test
  ```

- [ ] The built gem works in an empty environment:

  ```sh
  dir=$(mktemp -d) && gem build network_manager.gemspec -o "$dir/nm.gem"
  GEM_HOME="$dir/gems" GEM_PATH="$dir/gems" gem install "$dir/nm.gem"
  GEM_HOME="$dir/gems" GEM_PATH="$dir/gems" ruby examples/status.rb
  ```

## 3. Publish

- [ ] Commit as `chore(release): X.Y.Z`. The working tree must be clean.
- [ ] `git remote get-url --push origin` is the right repository and account
- [ ] `gem signin` with the RubyGems account that owns the gem (needs two-factor login)
- [ ] `bundle exec rake release`. It builds the gem, tags `vX.Y.Z`, pushes the commits
      and the tag to GitHub, and publishes the gem to RubyGems.

## 4. Check

- [ ] The page on <https://rubygems.org/gems/network_manager> has the right version and links
- [ ] `gem install network_manager` works in an empty environment (see above)
- [ ] The documentation appears on <https://rubydoc.info/gems/network_manager>
- [ ] Create a GitHub release for the tag with the text from the changelog
