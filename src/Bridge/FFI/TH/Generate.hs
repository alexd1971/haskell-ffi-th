{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE TemplateHaskell #-}

-- | Generate Template Haskell declarations for requested FFI exports.
module Bridge.FFI.TH.Generate
  ( deriveSpec
  ) where

import Foreign.C.Types (CInt)
import Foreign.Ptr (Ptr)
import Foreign.Storable (alignment, peek, poke, sizeOf)
import Language.Haskell.TH

import Bridge.FFI.TH.Decode
import Bridge.FFI.TH.Types

-- | Generate manifest metadata and declarations for one requested export.
deriveSpec :: ExportSpec -> Q (DerivedSpec, [Dec])
deriveSpec (ExportFunction export) = deriveFunctionExport export
deriveSpec (ExportStorable export) = deriveStorableExport export

deriveFunctionExport :: FunctionExport -> Q (DerivedSpec, [Dec])
deriveFunctionExport FunctionExport { exportSymbol, exportFunction } = do
  functionType <- reifyFunctionType exportFunction
  FunctionType { functionParameters, functionResult, functionReturnsIO } <-
    decodeFunctionType exportFunction functionType
  arguments <- traverse (const (newName "arg")) functionParameters
  let wrapperName = mkName ("ffi_" <> exportSymbol)
      wrapperType = wrapperFunctionType functionParameters functionResult
      sourceCall =
        apply exportFunction
          ( zipWith
              (\FfiType { ffiFromForeign } -> ffiFromForeign . VarE)
              functionParameters
              arguments
          )
      wrapperBody = wrapResult functionReturnsIO functionResult sourceCall
      derivedExport =
        DerivedFunction
          { derivedSymbol = exportSymbol
          , derivedFunction = exportFunction
          , derivedResult = ffiManifestType functionResult
          , derivedParameters = map ffiManifestType functionParameters
          }
  pure
    ( DerivedFunctionSpec derivedExport
    , [ SigD wrapperName wrapperType
      , FunD wrapperName [Clause (map VarP arguments) (NormalB wrapperBody) []]
      , ForeignD (ExportF CCall exportSymbol wrapperName wrapperType)
      ]
    )

deriveStorableExport :: StorableExport -> Q (DerivedSpec, [Dec])
deriveStorableExport StorableExport { storableSymbolPrefix, storableTypeName } = do
  fields <- reifyRecordFields storableTypeName
  derivedFields <- traverse (deriveStorableField storableTypeName storableSymbolPrefix) fields
  let sizeOfSymbol = storableSymbolPrefix <> "_size_of"
      alignmentSymbol = storableSymbolPrefix <> "_alignment"
      derivedStorable =
        DerivedStorable
          { derivedStorableName = nameBase storableTypeName
          , derivedStorableSymbolPrefix = storableSymbolPrefix
          , derivedStorableSizeOfSymbol = sizeOfSymbol
          , derivedStorableAlignmentSymbol = alignmentSymbol
          , derivedStorableFields = map fst derivedFields
          }
  declarations <-
    concat
      <$> sequence
      [ deriveSizeOfDeclaration sizeOfSymbol storableTypeName
      , deriveAlignmentDeclaration alignmentSymbol storableTypeName
      ]
  pure (DerivedStorableSpec derivedStorable, declarations <> concatMap snd derivedFields)

deriveSizeOfDeclaration :: String -> Name -> Q [Dec]
deriveSizeOfDeclaration symbol typeName =
  deriveNoArgIntDeclaration symbol (AppE (VarE 'sizeOf) (typedUndefined typeName))

deriveAlignmentDeclaration :: String -> Name -> Q [Dec]
deriveAlignmentDeclaration symbol typeName =
  deriveNoArgIntDeclaration symbol (AppE (VarE 'alignment) (typedUndefined typeName))

deriveNoArgIntDeclaration :: String -> Exp -> Q [Dec]
deriveNoArgIntDeclaration symbol body = do
  let wrapperName = mkName ("ffi_" <> symbol)
      wrapperType = AppT (ConT ''IO) (ConT ''CInt)
      wrapperBody = AppE (VarE 'pure) (AppE (VarE 'fromIntegral) body)
  pure
    ( withSignatureAndExport
        ( FunD
            wrapperName
            [ Clause [] (NormalB wrapperBody) []
            ]
        )
        (wrapperName, wrapperType, symbol)
    )

deriveStorableField ::
  Name ->
  String ->
  (Name, Type) ->
  Q (DerivedStorableField, [Dec])
deriveStorableField typeName symbolPrefix (fieldName, fieldType) = do
  fieldFfiType <- decodeFfiType fieldName fieldType
  pointer <- newName "pointer"
  value <- newName "value"
  current <- newName "current"
  let fieldBaseName = nameBase fieldName
      getterSymbol = symbolPrefix <> "_get_" <> fieldBaseName
      setterSymbol = symbolPrefix <> "_set_" <> fieldBaseName
      getterName = mkName ("ffi_" <> getterSymbol)
      setterName = mkName ("ffi_" <> setterSymbol)
      pointerType_ = AppT (ConT ''Ptr) (ConT typeName)
      getterType = arrowType [pointerType_] (AppT (ConT ''IO) (ffiType fieldFfiType))
      setterType = arrowType [pointerType_, ffiType fieldFfiType] (AppT (ConT ''IO) (TupleT 0))
      getterBody =
        AppE
          (AppE (VarE 'fmap) (convertResultLambda fieldFfiType))
          ( AppE
              (AppE (VarE 'fmap) (VarE fieldName))
              (AppE (VarE 'peek) (VarE pointer))
          )
      setterBody =
        DoE
          Nothing
          [ BindS (VarP current) (AppE (VarE 'peek) (VarE pointer))
          , NoBindS
              ( apply
                  'poke
                  [ VarE pointer
                  , RecUpdE
                      (VarE current)
                      [(fieldName, ffiFromForeign fieldFfiType (VarE value))]
                  ]
              )
          ]
      derivedField =
        DerivedStorableField
          { derivedFieldName = fieldBaseName
          , derivedFieldType = ffiManifestType fieldFfiType
          , derivedFieldGetterSymbol = getterSymbol
          , derivedFieldSetterSymbol = setterSymbol
          }
      getterDeclarations =
        FunD getterName [Clause [VarP pointer] (NormalB getterBody) []]
          `withSignatureAndExport` (getterName, getterType, getterSymbol)
      setterDeclarations =
        FunD setterName [Clause [VarP pointer, VarP value] (NormalB setterBody) []]
          `withSignatureAndExport` (setterName, setterType, setterSymbol)
  pure (derivedField, getterDeclarations <> setterDeclarations)

withSignatureAndExport :: Dec -> (Name, Type, String) -> [Dec]
withSignatureAndExport declaration (name, type_, symbol) =
  [ SigD name type_
  , declaration
  , ForeignD (ExportF CCall symbol name type_)
  ]

typedUndefined :: Name -> Exp
typedUndefined typeName =
  SigE (VarE 'undefined) (ConT typeName)

reifyRecordFields :: Name -> Q [(Name, Type)]
reifyRecordFields typeName = do
  info <- reify typeName
  case info of
    TyConI (DataD _ _ [] _ [constructor] _) ->
      recordFieldsFromConstructor typeName constructor
    TyConI (NewtypeD _ _ [] _ constructor _) ->
      recordFieldsFromConstructor typeName constructor
    TyConI (DataD {}) ->
      fail ("Expected a monomorphic single-constructor record type: " <> show typeName)
    TyConI (NewtypeD {}) ->
      fail ("Expected a monomorphic single-constructor record type: " <> show typeName)
    _ ->
      fail ("Expected a type constructor name: " <> show typeName)

recordFieldsFromConstructor :: Name -> Con -> Q [(Name, Type)]
recordFieldsFromConstructor _typeName (RecC _ fields) =
  pure [(fieldName, fieldType) | (fieldName, _, fieldType) <- fields]
recordFieldsFromConstructor typeName (ForallC _ _ constructor) =
  recordFieldsFromConstructor typeName constructor
recordFieldsFromConstructor typeName _ =
  fail ("Expected a record constructor for Storable accessors: " <> show typeName)

arrowType :: [Type] -> Type -> Type
arrowType arguments result = foldr (AppT . AppT ArrowT) result arguments

wrapperFunctionType :: [FfiType] -> FfiType -> Type
wrapperFunctionType parameters result =
  arrowType (map ffiType parameters) (AppT (ConT ''IO) (ffiType result))

apply :: Name -> [Exp] -> Exp
apply functionName = foldl AppE (VarE functionName)

wrapResult :: Bool -> FfiType -> Exp -> Exp
wrapResult returnsIO result sourceCall =
  case (returnsIO, isVoid result) of
    (False, False) -> AppE (VarE 'pure) (ffiToForeign result sourceCall)
    (False, True) -> AppE (VarE 'pure) sourceCall
    (True, False) -> AppE (AppE (VarE 'fmap) (convertResultLambda result)) sourceCall
    (True, True) -> sourceCall

isVoid :: FfiType -> Bool
isVoid FfiType { ffiManifestType = ManifestType "void" } = True
isVoid _ = False

convertResultLambda :: FfiType -> Exp
convertResultLambda result =
  LamE [VarP value] (ffiToForeign result (VarE value))
  where
    value = mkName "value"

reifyFunctionType :: Name -> Q Type
reifyFunctionType functionName = do
  info <- reify functionName
  case info of
    VarI _ type_ _ -> pure type_
    _ -> fail ("Expected a function name: " <> show functionName)
