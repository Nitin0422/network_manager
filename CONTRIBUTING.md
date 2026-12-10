# Contributing

Bug reports and pull requests are welcome on
[GitHub](https://github.com/Nitin0422/network_manager/issues).

## Reporting a bug

Please include the output of `NetworkManager --version` and `ruby --version`, the code
that shows the problem, and the full error message. **Remove passwords** and, if you
like, network names.

## Making a change

```sh
bundle install
bundle exec rake                   # linter and unit tests; needs no NetworkManager
bundle exec rake test:integration  # needs the setup in docs/TESTING.md
```

- Add tests. Unit tests use the fake bus in `test/support`. If NetworkManager's own
  behaviour matters, add an integration test too.
- Follow the safety rules in [docs/TESTING.md](docs/TESTING.md): integration tests run
  on a real machine and must only touch the `nmrb-*` devices.
- Document public methods. `bundle exec yard stats --list-undoc` should list nothing.
- Code has to work with Ruby 3.2 and NetworkManager 1.30.
- Add a line to [CHANGELOG.md](CHANGELOG.md) if users will notice the change.
- Commit messages look like `feat(wifi): join hidden networks`.

[docs/decisions](docs/decisions) explains the design of the event loop.
