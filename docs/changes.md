# Changes

## 0.1.0.0 — 2026-08-05

### Renamed environment variables

Renamed `FLUTTER_HASKELL_FFI_MANIFEST` to `HASKELL_FFI_MANIFEST` and
`FLUTTER_HASKELL_FFI_LIBRARY_NAME` to `HASKELL_FFI_LIBRARY_NAME`.

The package has no direct ties to Flutter; the generated manifest can be
consumed by any FFI API generator, not just the Dart one. The Flutter-specific
prefix was dropped to reflect that.

### Consumer impact

Consumer flakes that set the old env vars in `preConfigure` must be updated to
the new names. A stale consumer lock file that still points at a pre-rename
`haskell-ffi-th` revision will silently skip manifest emission: the splice
looks up the new env var name, finds nothing, and writes no manifest, while the
consumer's `preConfigure` still exports the old (now-unused) variable.

This is how `tic-tac-toe-hs` first hit the missing-manifest failure after the
rename. The fix is to refresh the `haskell-ffi-th` flake input so the lock
matches the renamed revision.
