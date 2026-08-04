# haskell-ffi-th

Template Haskell helpers for exporting Haskell functions through `foreign export`
and generating a JSON manifest that can be consumed by a Dart FFI API generator.

The package is intentionally independent from Flutter packaging. A consumer
package describes its exported Haskell API with `foreignExport` and
`foreignStorable`, then uses `deriveForeignExports` to generate C-callable
wrappers.
