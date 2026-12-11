{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Legacy Generate wire codec for callers that supply their own HTTP and record framing.
-- Use "Ollama.Native.Operations" for prepared Generate operations.
module Ollama.Generate
  ( GenerateRequest (..)
  , mkGenerateRequest
  , encodeGenerateRequest
  , generateEndpoint
  , generateMethod
  , generatePath
  , generateContentType
  , generateSuccessStatus
  , GenerateResponse (..)
  , GenerateChunk (..)
  , DetailedChunk (..)
  , decodeGenerateResponse
  , decodeDetailedResponse
  , GenerateIncomplete (..)
  , validateGenerateCompletion
  ) where

import Prelude
  ( Bool (False, True), Either (Left, Right), Eq, Int, Maybe (Nothing, Just), Show, String
  , any, either, fail, fmap, maybe, mempty, null, pure, ($), (.), (==), (&&), (||), (<>), (<$>)
  )
import Data.Aeson (Object, Value, withObject, (.:), (.:!))
import qualified Data.Aeson.Encoding as Encoding (encodingToLazyByteString, pairs)
import qualified Data.Aeson.KeyMap as KeyMap (member)
import Data.Aeson.Types (Parser, parseEither)
import Data.ByteString (ByteString)
import qualified Data.ByteString.Lazy as LBS (ByteString)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Ollama.GenerationFields
  ( KeepAlive, Logprob, Logprobs, RequestFormat, ResponseMetadata, field, formatField, keepAliveField
  , optional, optionsField, parseLogprobs, parseMetadata, probabilityFields
  )
import Ollama.Internal.CheckedJSON (decodeChecked)
import Ollama.Internal.JSONEndpoint
  (JSONEndpoint, endpointMethod, endpointPath, endpointContentType, endpointSuccessStatus, postJSON)
import Ollama.JSON (CheckedObject)
import Ollama.Model (Model, modelText)

-- | Endpoint metadata for the legacy @POST /api/generate@ codec.
generateEndpoint :: JSONEndpoint
generateEndpoint = postJSON "/api/generate"

-- | HTTP method, origin-relative path and request content type for Generate.
generateMethod, generatePath, generateContentType :: ByteString
generateMethod = endpointMethod generateEndpoint
generatePath = endpointPath generateEndpoint
generateContentType = endpointContentType generateEndpoint

-- | Expected HTTP status for a successful Generate response.
generateSuccessStatus :: Int
generateSuccessStatus = endpointSuccessStatus generateEndpoint

-- | A text prompt, system instruction, stream flag and optional model controls.
-- Supply images as already base64-encoded text.
data GenerateRequest = GenerateRequest
  { requestModel :: Model
  , requestPrompt :: Text
  , requestSystem :: Text
  , requestStream :: Bool
  , requestThink :: Maybe Bool
  , requestSuffix :: Maybe Text
  , requestImages :: [Text]
  , requestFormat :: Maybe RequestFormat
  , requestRaw :: Maybe Bool
  , requestKeepAlive :: Maybe KeepAlive
  , requestOptions :: Maybe CheckedObject
  , requestLogprobs :: Maybe Logprobs
  }

-- | Build a request from a model, prompt, system instruction and stream flag.
-- All optional controls start unset and the image list starts empty.
mkGenerateRequest :: Model -> Text -> Text -> Bool -> GenerateRequest
mkGenerateRequest model prompt system streaming = GenerateRequest
  { requestModel = model
  , requestPrompt = prompt
  , requestSystem = system
  , requestStream = streaming
  , requestThink = Nothing
  , requestSuffix = Nothing
  , requestImages = []
  , requestFormat = Nothing
  , requestRaw = Nothing
  , requestKeepAlive = Nothing
  , requestOptions = Nothing
  , requestLogprobs = Nothing
  }

-- | Encode the request body as JSON, preserving the number spellings in
-- checked objects. Raw mode omits the system instruction.
encodeGenerateRequest :: GenerateRequest -> LBS.ByteString
encodeGenerateRequest request = Encoding.encodingToLazyByteString $ Encoding.pairs $
  field "model" (modelText (requestModel request))
  <> field "prompt" (requestPrompt request)
  <> (if requestRaw request == Just True then mempty else field "system" (requestSystem request))
  <> field "stream" (requestStream request)
  <> optional "think" (requestThink request)
  <> optional "raw" (requestRaw request)
  <> optional "suffix" (requestSuffix request)
  <> (if null (requestImages request) then mempty else field "images" (requestImages request))
  <> maybe mempty formatField (requestFormat request)
  <> maybe mempty keepAliveField (requestKeepAlive request)
  <> maybe mempty optionsField (requestOptions request)
  <> maybe mempty probabilityFields (requestLogprobs request)

-- | A decoded Generate record or the message from a provider error envelope.
data GenerateResponse
  = Generated GenerateChunk
  | ProviderError Text
  deriving (Eq, Show)

-- | One record of generated text with optional thinking and completion reason.
-- The done flag marks the final record and that record can carry text.
data GenerateChunk = GenerateChunk
  { responseText :: Text
  , responseThinking :: Maybe Text
  , responseDone :: Bool
  , responseDoneReason :: Maybe Text
  }
  deriving (Eq, Show)

-- | Generate output with the requested log probabilities and terminal metrics.
data DetailedChunk = DetailedChunk
  { responseChunk :: GenerateChunk
  , responseLogprobs :: [Logprob]
  , responseMetadata :: Maybe ResponseMetadata
  }
  deriving (Eq, Show)

-- A Value has already lost duplicate-key information. Keep its schema
-- parser private so public byte decoding always checks the original keys.
parseResponse :: Bool -> Bool -> Maybe Object -> Value -> Parser (Either Text DetailedChunk)
parseResponse includeLogprobs includeMetrics projection = withObject "Ollama generate response" $ \fields ->
  if KeyMap.member "error" fields
    then
      if any (\key -> KeyMap.member key fields) ["response", "thinking", "done", "done_reason"]
        then fail "Ollama error object contains generation fields"
        else Left <$> fields .: "error"
    -- (.:!) parses present values as Text, so explicit null is rejected.
    else do
      body <- fields .: "response"
      thinking <- fields .:! "thinking"
      done <- fields .: "done"
      reason <- fields .:! "done_reason"
      let numericFields = fromMaybe fields projection
          records = if includeLogprobs then parseLogprobs numericFields else []
          metadata = if includeMetrics && done then Just (parseMetadata numericFields) else Nothing
      pure (Right (DetailedChunk (GenerateChunk body thinking done reason) records metadata))

-- | Decode one complete JSON object, either a buffered reply or a framed
-- stream record. A success object must contain string response text and a
-- Boolean done flag. The outer 'Either' reports structural or schema errors.
decodeGenerateResponse :: ByteString -> Either String GenerateResponse
decodeGenerateResponse =
  fmap (either ProviderError (Generated . responseChunk)) . decodeDetailedResponse False False

-- | Decode one complete JSON object with optional log probabilities and
-- terminal metrics, selected by the first and second flags respectively.
-- The outer 'Either' reports decoding errors. The inner left carries a
-- provider error message.
decodeDetailedResponse :: Bool -> Bool -> ByteString -> Either String (Either Text DetailedChunk)
decodeDetailedResponse includeLogprobs includeMetrics input = do
  (value, projection) <- decodeChecked (includeLogprobs || includeMetrics) input
  parseEither (parseResponse includeLogprobs includeMetrics projection) value

-- | The input ended before a successfully decoded terminal Generate record.
data GenerateIncomplete = GenerateIncomplete
  deriving (Eq, Show)

-- | Require the last successfully decoded record to have @done: true@.
-- An absent record or a progress record is incomplete.
validateGenerateCompletion :: Maybe GenerateChunk -> Either GenerateIncomplete ()
validateGenerateCompletion (Just chunk) | responseDone chunk = Right ()
validateGenerateCompletion _ = Left GenerateIncomplete
