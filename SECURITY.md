# Security

EasyAnonymizer has two parts, and both run in Apple's sandbox:

- **The app** reads the files you give it and writes the copies. It has no permission to use the network. Updates are
  loaded by Sparkle's own helper, which can't see your files.
- **The Finder extension** only adds the entries to the right-click menu. For a click it leaves a note with the file paths
  in the folder it shares with the app, and opens an `easyanonymizer://request/…` link.

Another app could open such a link, but without a note in the shared folder nothing happens. Every note is used once.

Work files are kept in a private temporary folder and deleted when the window closes.

## What counts as a security problem

- Something private stays in a copy although EasyAnonymizer says "nothing left"
- A file that makes the app send, change or delete something

Report it privately through GitHub: https://github.com/S4kr0s/EasyAnonymizer/security/advisories/new. Please don't open a
public issue, and never attach a private file. A made-up example that shows the same problem is best.
