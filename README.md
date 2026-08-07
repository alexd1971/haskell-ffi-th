# haskell-ffi-th

Template Haskell helpers for exposing Haskell functions and records through
`foreign export`, plus a JSON manifest describing every exported symbol for
whatever native-side tool turns that manifest into language bindings (Dart,
Swift, Kotlin, or anything else that can read JSON).

You point it at functions and record types that already exist — in your own
package or in a dependency — and name the C symbols you want; nothing in the
library being exposed has to change or know about FFI. The package only
generates C-ABI-callable Haskell code and a JSON description of that ABI. Any
binding generator can consume the manifest.

## Why

Hand-writing `foreign export ccall "sym" wrapper :: ...` for every function you
want to call from native code means writing a marshalling wrapper per
function and keeping a separate description of the ABI in sync by hand. This
package generates the wrapper, the `foreign export` declaration, and the ABI
description from the existing Haskell function — you only name the function
and the C symbol.

## Usage

The library being exposed is ordinary Haskell — nothing about it is aware of
FFI or of `haskell-ffi-th`:

```haskell
module MyApi (add, makePoint, Point (..)) where

data Point = Point { pointX :: Int, pointY :: Int }

add :: Int -> Int -> Int
add x y = x + y

makePoint :: Int -> Int -> Point
makePoint = Point
```

In one separate module, name the functions and record types you want
exported and give each a C symbol. This is the only place that imports
`Bridge.FFI.TH`:

```haskell
{-# LANGUAGE TemplateHaskell #-}
module MyApi.FFI where

import Bridge.FFI.TH
import qualified MyApi

$(deriveForeignExports
    [ foreignExport "my_add" 'MyApi.add
    , foreignExport "my_make_point" 'MyApi.makePoint
    , foreignStorable "point" ''MyApi.Point
    ])
```

`MyApi` above is just a `Name`/`Name` reference — it can be a module from
your own package or from any dependency already in `build-depends`; it does
not need to be written with `haskell-ffi-th` in mind.

- `foreignExport symbol functionName` wraps an existing Haskell function
  (`Name`, referenced with `'`) as `foreign export ccall symbol`. Pure
  functions are wrapped in `IO`; functions that already return `IO` keep
  their effects.
- `foreignStorable symbolPrefix typeName` generates `Storable`-backed pointer
  accessors for a monomorphic, single-constructor record type (referenced
  with `''`): `<prefix>_size_of`, `<prefix>_alignment`, and a
  `<prefix>_get_<field>` / `<prefix>_set_<field>` pair per record field. A caller
  gets opaque pointer-based accessors, not a guessed copy of the Haskell memory
  layout.
- `deriveForeignExports specs` runs both of the above and, when
  `HASKELL_FFI_MANIFEST` is set, writes the JSON manifest for the given specs.

Call `deriveForeignExports` exactly once per package, from a single module
that lists every export. Each call **overwrites** the manifest file with only
the specs passed to that call; it does not merge across multiple splice
invocations or modules.

## Supported types

| Haskell type | Manifest type | Notes |
| --- | --- | --- |
| `Int8`/`Word8` … `Int64`/`Word64` | `int8`/`uint8` … `int64`/`uint64` | converted with `fromIntegral` |
| `CSChar`/`CUChar` … `CLLong`/`CULLong` | `int8`/`uint8` … `int64`/`uint64` | passed through unchanged |
| `Float`/`Double`, `CFloat`/`CDouble` | `float`/`double` | converted with `realToFrac` where needed |
| `Bool` | `bool` | marshalled as `CInt` (`0`/`1`) |
| `()` | `void` | |
| `Ptr a` | `cstring` (for `Ptr CChar`/`Ptr CSChar`) or `pointer` | passed through unchanged |
| `FunPtr a` | `funptr` | opaque |
| `StablePtr a` | `stableptr` | opaque; use for returning Haskell-managed handles |

Type synonyms are resolved before matching. Any other type fails at splice
(compile) time with `Unsupported FFI type for <function>: <type>` — there is
no silent fallback.

`foreignStorable` only accepts a monomorphic, single-constructor record type
with a `Storable` instance; each field type must itself be one of the types
above.

### `StablePtr`-based handles

`StablePtr` is the way to hand a native caller an opaque, Haskell-managed
handle to mutable state it cannot inspect directly — a game session, a
database connection, anything with a lifecycle. The native side just holds
the pointer and passes it back into later calls; only Haskell ever
dereferences it.

```haskell
module MyApi.Counter (CounterHandle, newCounter, increment, readCounter, freeCounter) where

import Data.IORef (IORef, newIORef, modifyIORef', readIORef)
import Foreign.StablePtr (StablePtr, newStablePtr, deRefStablePtr, freeStablePtr)

type CounterHandle = StablePtr (IORef Int)

newCounter :: IO CounterHandle
newCounter = newIORef 0 >>= newStablePtr

increment :: CounterHandle -> IO ()
increment h = deRefStablePtr h >>= \ref -> modifyIORef' ref (+ 1)

readCounter :: CounterHandle -> IO Int
readCounter h = deRefStablePtr h >>= readIORef

freeCounter :: CounterHandle -> IO ()
freeCounter = freeStablePtr
```

```haskell
$(deriveForeignExports
    [ foreignExport "counter_new" 'MyApi.Counter.newCounter
    , foreignExport "counter_increment" 'MyApi.Counter.increment
    , foreignExport "counter_read" 'MyApi.Counter.readCounter
    , foreignExport "counter_free" 'MyApi.Counter.freeCounter
    ])
```

The native side treats the handle as an opaque pointer: create it with
`counter_new`, pass it back into `counter_increment`/`counter_read`, and call
`counter_free` when done. Forgetting to call the `free` export leaks the
`StablePtr` — this package does not add any automatic lifecycle management.

## Manifest

Set `HASKELL_FFI_MANIFEST=<path>` before compiling the module that calls
`deriveForeignExports`; optionally set `HASKELL_FFI_LIBRARY_NAME=<name>` (used
as the `libraryName` field, defaults to `haskell`). If `HASKELL_FFI_MANIFEST`
is unset, no manifest is written — this is safe for normal `cabal build`/`ghci`
use outside the packaging pipeline.

The manifest is only regenerated when the module containing the splice is
recompiled. An unrelated incremental rebuild that skips that module leaves a
stale manifest file in place.

Shape:

This is the manifest for the `MyApi.FFI` module from "Usage" above, plus the
`counter_new` export from "`StablePtr`-based handles":

```json
{
  "className": "HaskellApi",
  "libraryName": "my_consumer",
  "functions": [
    {
      "name": "add",
      "symbol": "my_add",
      "result": "int32",
      "params": [
        { "name": "arg0", "type": "int32" },
        { "name": "arg1", "type": "int32" }
      ]
    },
    {
      "name": "newCounter",
      "symbol": "counter_new",
      "result": "stableptr",
      "params": []
    }
  ],
  "storables": [
    {
      "name": "Point",
      "symbolPrefix": "point",
      "sizeOfSymbol": "point_size_of",
      "alignmentSymbol": "point_alignment",
      "fields": [
        {
          "name": "x",
          "type": "int32",
          "getterSymbol": "point_get_x",
          "setterSymbol": "point_set_x"
        }
      ]
    }
  ]
}
```

## Using it in a cross build

This package itself uses Template Haskell (the `deriveForeignExports` splice
and the record-derivation in `foreignStorable`). Template Haskell splices run
at compile time *on the build machine*, so when cross-compiling — building
for a CPU/OS other than the one running the compiler, e.g. Android or iOS
from an `x86_64-linux` machine — the cross-GHC cannot execute the splice
itself. A TH-cross tool such as
[`template-haskell-cross`](https://github.com/alexd1971/template-haskell-cross)
solves this by running the splice as native code on the host and feeding the
resulting AST back into the cross-compiler, instead of relying on a remote
`iserv`/emulator or a target-side interpreter.

`haskell-ffi-th` is consumed as a Nix dependency, not built standalone:
reference the checked-in `nix/generated/haskell-ffi-th.nix` as a
`localPackages` entry passed into `template-haskell-cross`'s `buildPackage`,
alongside the manifest environment variables.

```nix
# flake.nix of a consumer package
{
  inputs = {
    th-cross.url = "github:alexd1971/template-haskell-cross";
    haskell-ffi-th.url = "github:alexd1971/haskell-ffi-th";
  };

  outputs = { th-cross, haskell-ffi-th, ... }:
    let
      system = "x86_64-linux";
      thCross = th-cross.lib.${system}.mkCrossFor {
        ghcVersion = "9.10.3";
        target = "aarch64-android";
      };
    in
    {
      packages.${system}.default =
        thCross.buildPackage {
          packageFile = ./nix/generated/my-consumer.nix;
          localPackages = {
            haskell-ffi-th.packageFile = haskell-ffi-th + "/nix/generated/haskell-ffi-th.nix";
          };
          derivationArgs.preConfigure = ''
            export HASKELL_FFI_MANIFEST="$out/ffi-manifest.json"
            export HASKELL_FFI_LIBRARY_NAME="my_consumer"
            mkdir -p "$(dirname "$HASKELL_FFI_MANIFEST")"
          '';
        };
    };
}
```

Your consumer's `.cabal` file needs `haskell-ffi-th` in `build-depends` like
any other library, and a module that calls `deriveForeignExports` (see
"Usage" above). That is everything `haskell-ffi-th` itself requires; running
a native-side generator over the resulting manifest and packaging the result
for a specific mobile/desktop target is outside this package's scope.

## Development

```bash
nix build .           # build with nixpkgs' GHC 9.10.3, outside a cross build
nix develop            # cabal-install + GHC 9.10.3
```

If you change `haskell-ffi-th.cabal`, regenerate the checked-in expression
consumers depend on:

```bash
cd nix/generated && cabal2nix .. > haskell-ffi-th.nix
```

## Further reading

- [`docs/changes.md`](docs/changes.md) — notable behavior changes and their
  consumer impact.
- [`docs/future-work.md`](docs/future-work.md) — planned extensions (C header
  generation, automatic `StablePtr` lifecycle helpers).

## License

BSD 3-Clause, see [`LICENSE`](LICENSE).
