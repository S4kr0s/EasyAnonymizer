# Contributing

Bug reports, ideas and pull requests are welcome.

- **Never attach a private file.** Rebuild the problem with made-up data.
- **Bugs:** give your macOS version, the EasyAnonymizer version and the kind of file.
- **Something private was left in a copy:** report it as SECURITY.md describes, not as an issue.
- **Pull requests:** keep them small, and say what you tested. `swift test`, `Tests/Leak/run.sh --no-model` and `./build.sh`
  must pass. A new format needs a case in `Tests/Leak`.
- **Nothing leaves the Mac:** no network code, no servers, no telemetry. `PromiseTests` checks this.
- **Text in the app** is written as `L("English", "Deutsch")`. If you don't speak German, put the English text in both and
  say so.

By contributing you agree that your work is licensed under the GPL-3.0, like the rest of EasyAnonymizer.
