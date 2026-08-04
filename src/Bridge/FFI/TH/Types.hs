{-# LANGUAGE NamedFieldPuns #-}

-- | Shared data model for the FFI export DSL, generated declarations, and
-- manifest rendering.
module Bridge.FFI.TH.Types
  ( ExportSpec (..)
  , FunctionExport (..)
  , StorableExport (..)
  , DerivedSpec (..)
  , DerivedFunction (..)
  , DerivedStorable (..)
  , DerivedStorableField (..)
  , FfiType (..)
  , FunctionType (..)
  , ManifestType (..)
  , foreignExport
  , foreignStorable
  ) where

import Language.Haskell.TH (Exp, Name, Type)

-- | A single requested export.
data ExportSpec
  -- | Export a Haskell function as a C-callable symbol.
  = ExportFunction FunctionExport
  -- | Export generated accessors for a record type with a 'Foreign.Storable.Storable'
  -- instance.
  | ExportStorable StorableExport

-- | User-facing function export request.
data FunctionExport = FunctionExport
  { exportSymbol :: String
    -- ^ C symbol to expose from the target shared library.
  , exportFunction :: Name
    -- ^ Template Haskell name of the Haskell function to wrap.
  }

-- | User-facing storable accessor export request.
data StorableExport = StorableExport
  { storableSymbolPrefix :: String
    -- ^ Prefix used for generated C symbols, for example @pair@ produces
    -- @pair_size_of@ and @pair_get_field@.
  , storableTypeName :: Name
    -- ^ Template Haskell name of a monomorphic single-constructor record type.
  }

-- | Export metadata after type checking and wrapper generation.
data DerivedSpec
  = DerivedFunctionSpec DerivedFunction
  | DerivedStorableSpec DerivedStorable

-- | Manifest data for an exported function.
data DerivedFunction = DerivedFunction
  { derivedSymbol :: String
  , derivedFunction :: Name
  , derivedResult :: ManifestType
  , derivedParameters :: [ManifestType]
  }

-- | Manifest data for generated 'Foreign.Storable.Storable' accessors.
data DerivedStorable = DerivedStorable
  { derivedStorableName :: String
  , derivedStorableSymbolPrefix :: String
  , derivedStorableSizeOfSymbol :: String
  , derivedStorableAlignmentSymbol :: String
  , derivedStorableFields :: [DerivedStorableField]
  }

-- | Manifest data for one generated storable field accessor pair.
data DerivedStorableField = DerivedStorableField
  { derivedFieldName :: String
  , derivedFieldType :: ManifestType
  , derivedFieldGetterSymbol :: String
  , derivedFieldSetterSymbol :: String
  }

-- | Internal representation of a supported FFI type.
--
-- The conversion functions translate between the Haskell API type and the
-- generated C ABI wrapper type.
data FfiType = FfiType
  { ffiManifestType :: ManifestType
  , ffiType :: Type
  , ffiFromForeign :: Exp -> Exp
  , ffiToForeign :: Exp -> Exp
  }

-- | Decoded Haskell function shape.
data FunctionType = FunctionType
  { functionParameters :: [FfiType]
  , functionResult :: FfiType
  , functionReturnsIO :: Bool
  }

-- | Type name written to the JSON manifest and consumed by the Dart generator.
newtype ManifestType = ManifestType String

-- | Export a Haskell function as a C-callable symbol.
--
-- Example:
--
-- @
-- $(deriveForeignExports
--     [ foreignExport "haskell_add_int32" 'Lib.addInt32
--     ])
-- @
foreignExport :: String -> Name -> ExportSpec
foreignExport symbol function = ExportFunction (FunctionExport symbol function)

-- | Export generated 'Foreign.Storable.Storable' accessors for a record type.
--
-- The generated functions use the type's existing 'Foreign.Storable.Storable'
-- instance on the Haskell side. Dart receives opaque pointer-based getters and
-- setters, not a guessed copy of the Haskell memory layout.
foreignStorable :: String -> Name -> ExportSpec
foreignStorable symbolPrefix typeName =
  ExportStorable (StorableExport symbolPrefix typeName)
