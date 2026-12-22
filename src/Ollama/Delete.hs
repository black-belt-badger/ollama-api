{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Direct codec for deleting a model. After accepting the HTTP status,
-- use 'decodeDeleteSuccessBody' to check that the reply contains zero bytes.
module Ollama.Delete
  ( DeleteRequest
  , mkDeleteRequest
  , deleteModelName
  , deleteMethod
  , deletePath
  , deleteContentType
  , deleteSuccessStatus
  , encodeDeleteRequest
  , DeleteResponseError (..)
  , decodeDeleteSuccessBody
  ) where

import Data.Aeson (encode, object, (.=))
import qualified Data.ByteString as BS (null)
import Data.ByteString (ByteString)
import qualified Data.ByteString.Lazy as LBS (ByteString)
import Data.Text (Text)
import Ollama.Model (Model, mkModel, modelText)
import Prelude (Either (Left, Right), Eq, Int, Maybe, Show, fmap, not, otherwise, (.))

-- | A request to delete a validated model identifier.
newtype DeleteRequest = DeleteRequest Model
  deriving (Eq, Show)

-- | Construct a deletion request from a model name. Empty and whitespace-only
-- names are rejected and accepted names keep their original spelling.
mkDeleteRequest :: Text -> Maybe DeleteRequest
mkDeleteRequest = fmap DeleteRequest . mkModel

deleteModelName :: DeleteRequest -> Text
deleteModelName (DeleteRequest value) = modelText value

deleteMethod :: ByteString
deleteMethod = "DELETE"

deletePath :: ByteString
deletePath = "/api/delete"

deleteContentType :: ByteString
deleteContentType = "application/json"

deleteSuccessStatus :: Int
deleteSuccessStatus = 200

encodeDeleteRequest :: DeleteRequest -> LBS.ByteString
encodeDeleteRequest (DeleteRequest name) = encode (object ["model" .= modelText name])

data DeleteResponseError = UnexpectedDeleteBody
  deriving (Eq, Show)

-- The client admits only the declared successful HTTP status before calling
-- this pure body decoder. Error HTTP statuses belong to the executor.
decodeDeleteSuccessBody :: ByteString -> Either DeleteResponseError ()
decodeDeleteSuccessBody body
  | not (BS.null body) = Left UnexpectedDeleteBody
  | otherwise = Right ()
