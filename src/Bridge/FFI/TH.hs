-- | Template Haskell helpers for exposing Haskell functions to Dart through
-- @foreign export@ declarations.
--
-- A user module describes the exported API with 'foreignExport' and optional
-- 'foreignStorable' entries, then calls 'deriveForeignExports'. The splice
-- generates C-callable wrappers and, when @FLUTTER_HASKELL_FFI_MANIFEST@ is set,
-- writes the JSON manifest consumed by the Dart API generator.
module Bridge.FFI.TH
  ( foreignExport
  , foreignStorable
  , deriveForeignExports
  ) where

import Language.Haskell.TH (Dec, Q, runIO)

import Bridge.FFI.TH.Generate
import Bridge.FFI.TH.Manifest
import Bridge.FFI.TH.Types

-- | Generate @foreign export@ declarations and the Dart FFI manifest for the
-- given API description.
--
-- The generated wrappers normalize supported Haskell types to C ABI types.
-- Pure functions are wrapped into @IO@, while functions already returning @IO@
-- preserve their effects. Unsupported types fail at splice time.
deriveForeignExports :: [ExportSpec] -> Q [Dec]
deriveForeignExports specs = do
  derivedSpecs <- traverse deriveSpec specs
  runIO (writeManifest (map fst derivedSpecs))
  pure (concatMap snd derivedSpecs)
