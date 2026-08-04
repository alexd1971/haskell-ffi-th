{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE TemplateHaskell #-}

-- | Decode Template Haskell types into the C ABI types supported by the FFI
-- generator.
module Bridge.FFI.TH.Decode
  ( decodeFunctionType
  , decodeFfiType
  ) where

import Data.Int (Int16, Int32, Int64, Int8)
import Data.Word (Word16, Word32, Word64, Word8)
import Foreign.C.Types
  ( CChar
  , CDouble
  , CFloat
  , CInt
  , CLLong
  , CShort
  , CSChar
  , CUChar
  , CUInt
  , CULLong
  , CUShort
  )
import Foreign.Ptr (FunPtr, Ptr)
import Foreign.StablePtr (StablePtr)
import Language.Haskell.TH

import Bridge.FFI.TH.Types

-- | Decode a Haskell function type into parameter and result FFI types.
decodeFunctionType :: Name -> Type -> Q FunctionType
decodeFunctionType functionName type_ = do
  let (parameterTypes, resultType) = splitArrows type_
      (returnsIO, unwrappedResultType) = splitIOResult resultType
  parameters <- traverse (decodeFfiType functionName) parameterTypes
  result <- decodeFfiType functionName unwrappedResultType
  pure
    FunctionType
      { functionParameters = parameters
      , functionResult = result
      , functionReturnsIO = returnsIO
      }

splitArrows :: Type -> ([Type], Type)
splitArrows (ForallT _ _ type_) = splitArrows type_
splitArrows (SigT type_ _) = splitArrows type_
splitArrows (ParensT type_) = splitArrows type_
splitArrows (AppT (AppT ArrowT argument) result) =
  let (arguments, finalResult) = splitArrows result
  in (argument : arguments, finalResult)
splitArrows type_ = ([], type_)

splitIOResult :: Type -> (Bool, Type)
splitIOResult type_ =
  case normalizeType type_ of
    AppT (ConT ioName) result | ioName == ''IO -> (True, result)
    normalizedType -> (False, normalizedType)

-- | Decode one Haskell type into its generated wrapper representation.
decodeFfiType :: Name -> Type -> Q FfiType
decodeFfiType functionName type_ = do
  normalizedType <- normalizeTypeQ type_
  case lookupScalarType normalizedType of
    Just ffiType -> pure ffiType
    Nothing ->
      case normalizedType of
        TupleT 0 -> pure voidType
        AppT (ConT ptrName) pointee | ptrName == ''Ptr ->
          pure (pointerType pointee)
        AppT (ConT ptrName) pointee | ptrName == ''FunPtr ->
          pure (opaquePointerType "funptr" (AppT (ConT ''FunPtr) pointee))
        AppT (ConT ptrName) pointee | ptrName == ''StablePtr ->
          pure (opaquePointerType "stableptr" (AppT (ConT ''StablePtr) pointee))
        unsupportedType ->
          fail
            ( "Unsupported FFI type for " <> show functionName <> ": "
                <> pprint unsupportedType
            )

normalizeTypeQ :: Type -> Q Type
normalizeTypeQ (ForallT binders context type_) =
  ForallT binders context <$> normalizeTypeQ type_
normalizeTypeQ (SigT type_ _) = normalizeTypeQ type_
normalizeTypeQ (ParensT type_) = normalizeTypeQ type_
normalizeTypeQ (AppT left right) =
  AppT <$> normalizeTypeQ left <*> normalizeTypeQ right
normalizeTypeQ (ConT name) = do
  info <- reify name
  case info of
    TyConI (TySynD _ [] type_) -> normalizeTypeQ type_
    _ -> pure (ConT name)
normalizeTypeQ type_ = pure type_

normalizeType :: Type -> Type
normalizeType (SigT type_ _) = normalizeType type_
normalizeType (ParensT type_) = normalizeType type_
normalizeType type_ = type_

lookupScalarType :: Type -> Maybe FfiType
lookupScalarType type_ =
  lookup type_ scalarTypes

scalarTypes :: [(Type, FfiType)]
scalarTypes =
  [ intLike ''Int8 ''CSChar "int8"
  , intLike ''Word8 ''CUChar "uint8"
  , intLike ''Int16 ''CShort "int16"
  , intLike ''Word16 ''CUShort "uint16"
  , intLike ''Int32 ''CInt "int32"
  , intLike ''Word32 ''CUInt "uint32"
  , intLike ''Int64 ''CLLong "int64"
  , intLike ''Word64 ''CULLong "uint64"
  , cLike ''CSChar "int8"
  , cLike ''CUChar "uint8"
  , cLike ''CShort "int16"
  , cLike ''CUShort "uint16"
  , cLike ''CInt "int32"
  , cLike ''CUInt "uint32"
  , cLike ''CLLong "int64"
  , cLike ''CULLong "uint64"
  , realLike ''Float ''CFloat "float"
  , realLike ''Double ''CDouble "double"
  , cLike ''CFloat "float"
  , cLike ''CDouble "double"
  , boolLike
  ]

intLike :: Name -> Name -> String -> (Type, FfiType)
intLike sourceName foreignName manifestType =
  ( ConT sourceName
  , FfiType
      { ffiManifestType = ManifestType manifestType
      , ffiType = ConT foreignName
      , ffiFromForeign = AppE (VarE 'fromIntegral)
      , ffiToForeign = AppE (VarE 'fromIntegral)
      }
  )

realLike :: Name -> Name -> String -> (Type, FfiType)
realLike sourceName foreignName manifestType =
  ( ConT sourceName
  , FfiType
      { ffiManifestType = ManifestType manifestType
      , ffiType = ConT foreignName
      , ffiFromForeign = AppE (VarE 'realToFrac)
      , ffiToForeign = AppE (VarE 'realToFrac)
      }
  )

cLike :: Name -> String -> (Type, FfiType)
cLike name manifestType =
  ( ConT name
  , FfiType
      { ffiManifestType = ManifestType manifestType
      , ffiType = ConT name
      , ffiFromForeign = id
      , ffiToForeign = id
      }
  )

boolLike :: (Type, FfiType)
boolLike =
  ( ConT ''Bool
  , FfiType
      { ffiManifestType = ManifestType "bool"
      , ffiType = ConT ''CInt
      , ffiFromForeign =
          \expression ->
            InfixE (Just expression) (VarE '(/=)) (Just (LitE (IntegerL 0)))
      , ffiToForeign =
          \expression ->
            CondE expression (LitE (IntegerL 1)) (LitE (IntegerL 0))
      }
  )

voidType :: FfiType
voidType =
  FfiType
    { ffiManifestType = ManifestType "void"
    , ffiType = TupleT 0
    , ffiFromForeign = id
    , ffiToForeign = id
    }

pointerType :: Type -> FfiType
pointerType pointee =
  FfiType
    { ffiManifestType = pointerManifestType pointee
    , ffiType = AppT (ConT ''Ptr) pointee
    , ffiFromForeign = id
    , ffiToForeign = id
    }

opaquePointerType :: String -> Type -> FfiType
opaquePointerType manifestType type_ =
  FfiType
    { ffiManifestType = ManifestType manifestType
    , ffiType = type_
    , ffiFromForeign = id
    , ffiToForeign = id
    }

pointerManifestType :: Type -> ManifestType
pointerManifestType (ConT name)
  | name == ''CChar || name == ''CSChar = ManifestType "cstring"
  | otherwise = ManifestType "pointer"
pointerManifestType _ = ManifestType "pointer"
