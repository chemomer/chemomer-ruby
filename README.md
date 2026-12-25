# chemomer

The **Ruby binding for the [chemomer](https://github.com/chemomer/chemomer)
engine** — molfile in, InChI identifier / InChIKey out, driven through
the engine's C ABI with [FFI](https://github.com/ffi/ffi).

```ruby
require "chemomer"

inchi, inchikey = Chemomer.from_molfile(molfile_text)
aux = Chemomer.aux_from_molfile(molfile_text)
Chemomer.ffi_version # => 2
```

```bash
gem install chemomer
```

A thin wrapper by design: the engine (the byte-exact InChI port, gated
by the shared oracle corpus
[inchi-tests](https://github.com/chemomer/inchi-tests)) lives in the
chemomer repo; this gem owns only the FFI signatures and the packaging
— no engine code is vendored.

## Precompiled platform gems

`gem install chemomer` needs no Rust toolchain: the platform gems
(x86_64-linux-gnu, aarch64-linux-gnu, arm64-darwin, x86_64-darwin,
x64-mingw-ucrt, aarch64-mingw-ucrt) bundle the engine cdylib at
`lib/chemomer/native/libchemomer.{so,dylib,dll}`, built from the
engine at the pinned ref. The Linux gems are glibc builds tagged
`-linux-gnu` (not the generic `-linux`), so a musl host does not
resolve them and falls back to the source (`ruby`) gem — which
carries no cdylib.

## The library

The gem resolves the cdylib in this order:

1. `CHEMOMER_LIB` — the path to a built cdylib.
2. The gem-bundled cdylib (`lib/chemomer/native/`, platform gems).
3. The platform default sonames (`libchemomer.dylib` on macOS,
   `libchemomer.so` on Linux, `chemomer.dll` on Windows), resolved
   through the loader's search path — install the dylib on
   `LD_LIBRARY_PATH` / `DYLD_LIBRARY_PATH` or into a standard lib dir.

Without a platform gem (e.g. the source gem), build the cdylib from an
engine checkout:

```bash
cargo build --release   # in the chemomer repo
export CHEMOMER_LIB=$PWD/target/release/libchemomer.dylib
```

Errors surface as `Chemomer::Error` — engine failures carry the C
ABI's thread-local `chemomer_last_error` message, resolution failures
carry the remedy.

## Ractors

Worker Ractors derive identities through the gem (`Ractor` on Ruby
3.3+). The Ractor boundary follows one rule: **global read-only
content is shared; context is not.**

- **Global** (`Chemomer::Global`) — the FFI binding modules. They are
  built once on the main Ractor and published explicitly
  (`Global.publish`), which is safe because an attached function is a
  stateless C entry point and the error slot is thread-local. A
  worker reads the published module (`Global[name]`) and never
  writes: publishing from a worker raises `Chemomer::Error`.
- **Context** — anything per-call or per-Ractor stays local to the
  Ractor that built it; nothing in this gem needs to cross the
  boundary beyond the bindings.

Call each entry point a worker will use on the main Ractor first — the
first call publishes that surface's binding and loads the Ruby modules
behind it (Ruby 3.3 forbids autoload in a worker, so a worker must
never be the first to reach an entry point):

```ruby
Chemomer.from_molfile(molfile)              # main Ractor: publishes
Chemomer.rinchi_decode(rinchi, rauxinfo)    # main Ractor: publishes + loads Rinchi
worker = Ractor.new(molfile) { |m| Chemomer.from_molfile(m) }
inchi, inchikey = worker.value              # Ruby 3.3: worker.take
```

## Versioning

Runtime packages track the engine: `{engine semver}.{runtime version}`
(the same scheme as chemomer-py). This gem is `1.1.18.3` — engine
`1.1.18`, runtime `3`. An engine bump resets the counter (`1.1.19.0`);
a runtime-only change increments it (`1.1.18.4`).

## AuxInfo

`aux_from_molfile` needs the `chemomer_aux_from_molfile` C export — the
gem attaches the symbol on first use, so against an engine cdylib
without the export it raises `Chemomer::Error` saying exactly that.
Engine 1.1.18 ships the export.

## Test

```bash
bundle install
CHEMOMER_LIB=$PWD/../chemomer/target/release/libchemomer.dylib bundle exec rspec
```

Specs that need the cdylib gate on `CHEMOMER_LIB` and skip cleanly
without it; the rest run everywhere. CI builds the engine's main
cdylib and runs the full suite on ubuntu + macos, on every supported
Ruby (3.3, 3.4, 4.0, 4.1). The gem has no Ruby-ABI coupling — the
platform gems carry the engine cdylib through FFI — so a new Ruby
needs only its CI leg.

## Publishing

`release.yml` is dispatch-only: a version input (verified against
`lib/chemomer/version.rb`), then the build matrix — one precompiled
platform gem per platform (the engine cdylib built from the pinned
`ENGINE_REF`, the gem installed and smoked with `CHEMOMER_LIB` unset)
plus the source gem — a trusted-publishing push of every gem (OIDC
via `rubygems/configure-rubygems-credentials`, no stored credentials,
no environment) and a GitHub release carrying them.

The first publish of the gem name needs the RubyGems trusted publisher
registered first — gem `chemomer`, owner `chemomer`, repository
`chemomer/chemomer-ruby`, workflow `release.yml`, no environment — or
a local `gem push` for the very first version.

## License

MIT, same as the engine.
