{-# LANGUAGE NamedFieldPuns #-}

-- | Render the generated FFI metadata as the JSON manifest consumed by the Dart
-- API generator.
module Bridge.FFI.TH.Manifest
  ( writeManifest
  ) where

import Data.List (intercalate)
import Data.Maybe (fromMaybe)
import Language.Haskell.TH (nameBase)
import System.Environment (lookupEnv)

import Bridge.FFI.TH.Types

-- | Write the manifest when @FLUTTER_HASKELL_FFI_MANIFEST@ is present.
--
-- @FLUTTER_HASKELL_FFI_LIBRARY_NAME@ optionally overrides the Dart dynamic
-- library name; it defaults to @haskell@.
writeManifest :: [DerivedSpec] -> IO ()
writeManifest derivedSpecs = do
  outputPath <- lookupEnv "FLUTTER_HASKELL_FFI_MANIFEST"
  case outputPath of
    Nothing -> pure ()
    Just path -> do
      libraryName <- lookupEnv "FLUTTER_HASKELL_FFI_LIBRARY_NAME"
      writeFile path (manifestJson (fromMaybe "haskell" libraryName) derivedSpecs)

manifestJson :: String -> [DerivedSpec] -> String
manifestJson libraryName specs =
  "{\n"
    <> "  \"className\": \"HaskellApi\",\n"
    <> "  \"libraryName\": " <> jsonString libraryName <> ",\n"
    <> "  \"functions\": [\n"
    <> intercalate ",\n" (map renderFunction derivedFunctions)
    <> "  ],\n"
    <> "  \"storables\": [\n"
    <> intercalate ",\n" (map renderStorable derivedStorables)
    <> "  ]\n}\n"
  where
    derivedFunctions = [function | DerivedFunctionSpec function <- specs]
    derivedStorables = [storable | DerivedStorableSpec storable <- specs]

    renderFunction
      DerivedFunction { derivedSymbol, derivedFunction, derivedResult, derivedParameters } =
      "    {\n"
        <> "      \"name\": " <> jsonString (nameBase derivedFunction) <> ",\n"
        <> "      \"symbol\": " <> jsonString derivedSymbol <> ",\n"
        <> "      \"result\": " <> renderManifestType derivedResult <> ",\n"
        <> "      \"params\": [\n"
        <> intercalate ",\n" (zipWith renderParameter [(0 :: Int)..] derivedParameters)
        <> "\n"
        <> "      ]\n"
        <> "    }\n"

    renderStorable
      DerivedStorable
        { derivedStorableName
        , derivedStorableSymbolPrefix
        , derivedStorableSizeOfSymbol
        , derivedStorableAlignmentSymbol
        , derivedStorableFields
        } =
        "    {\n"
          <> "      \"name\": " <> jsonString derivedStorableName <> ",\n"
          <> "      \"symbolPrefix\": " <> jsonString derivedStorableSymbolPrefix <> ",\n"
          <> "      \"sizeOfSymbol\": " <> jsonString derivedStorableSizeOfSymbol <> ",\n"
          <> "      \"alignmentSymbol\": " <> jsonString derivedStorableAlignmentSymbol <> ",\n"
          <> "      \"fields\": [\n"
          <> intercalate ",\n" (map renderStorableField derivedStorableFields)
          <> "\n"
          <> "      ]\n"
          <> "    }\n"

    renderStorableField
      DerivedStorableField
        { derivedFieldName
        , derivedFieldType
        , derivedFieldGetterSymbol
        , derivedFieldSetterSymbol
        } =
        "        {\n"
          <> "          \"name\": " <> jsonString derivedFieldName <> ",\n"
          <> "          \"type\": " <> renderManifestType derivedFieldType <> ",\n"
          <> "          \"getterSymbol\": " <> jsonString derivedFieldGetterSymbol <> ",\n"
          <> "          \"setterSymbol\": " <> jsonString derivedFieldSetterSymbol <> "\n"
          <> "        }"

    renderParameter index manifestType =
      "        { \"name\": " <> jsonString ("arg" <> show index)
        <> ", \"type\": " <> renderManifestType manifestType <> " }"

renderManifestType :: ManifestType -> String
renderManifestType (ManifestType type_) = jsonString type_

jsonString :: String -> String
jsonString value =
  "\"" <> concatMap escape value <> "\""
  where
    escape '"' = "\\\""
    escape '\\' = "\\\\"
    escape '\n' = "\\n"
    escape '\r' = "\\r"
    escape '\t' = "\\t"
    escape char = [char]
