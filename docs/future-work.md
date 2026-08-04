# Future work

## C headers

The package currently writes a JSON manifest for Dart FFI generation. A generated
C header would be useful for non-Dart consumers and for documenting the exported
C ABI in a standard format.

Potential output:

- declarations for every generated `foreign export`;
- opaque pointer typedefs for pointer-like values;
- optional platform-specific export lists for linkers that need them.

This belongs in `haskell-ffi-th`, not in the Flutter bridge, because it describes
the generated C ABI rather than Flutter packaging.

## Automatic StablePtr result helpers

`StablePtr` is currently supported as an opaque FFI type when it appears in an
exported signature. The package does not yet generate lifecycle/accessor helpers
for complex Haskell results automatically.

A future extension could lower a result such as a tuple or record into:

- an exported function returning `StablePtr value`;
- field accessor exports;
- a `free` export that calls `freeStablePtr`.

This should remain explicit in the generated manifest so Dart bindings can model
ownership and require callers to release returned handles.
