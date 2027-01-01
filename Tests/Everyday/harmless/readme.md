# Flux Compiler
A small compiler for the Flux language. Requires Node 20.11.1 or Python 3.12 and about 200 MB of disk space.

## Install
```sh
npm install -g flux-compiler@2.4.0
flux build --target wasm32 --port 8080
```
## Configuration
| Option | Default | Description |
|---|---|---|
| `cacheDir` | `/tmp/flux` | where build results are stored |
| `logLevel` | `info` | one of `debug`, `info`, `warn` |
| `maxWorkers` | `4` | Grace period is 30 seconds |

Open http://localhost:8080 in Chrome or Safari. Build time dropped from 12.4 s to 3.1 s in version 2.4.0 (March 2025). Licensed under MIT.
