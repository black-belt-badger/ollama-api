{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Legacy Chat wire codec for callers that supply their own HTTP and record framing.
-- Use "Ollama.Native.Operations" for prepared Chat operations with tool support.
module Ollama.Chat
  ( ChatMessage (..)
  , ChatRequest (..)
  , mkChatRequest
  , encodeChatRequest
  , chatEndpoint
  , chatMethod
  , chatPath
  , chatContentType
  , chatSuccessStatus
  , ChatResponse (..)
  , ChatChunk (..)
  , decodeChatResponse
  , ChatIncomplete (..)
  , validateChatCompletion
  ) where

import Prelude
  ( Bool (True), Either (Left, Right), Eq, Int, Maybe (Nothing, Just), Show, String
  , any, fail, maybe, mempty, not, null, pure, ($), (.), (==), (&&), (||), (<>), (<$>), (<*>), (>>=)
  )
import Data.Aeson (Value, withObject, (.:), (.:!))
import qualified Data.Aeson.Encoding as Encoding (Series, encodingToLazyByteString, list, pair, pairs)
import qualified Data.Aeson.KeyMap as KeyMap (member)
import Data.Aeson.Types (Parser, parseEither)
import Data.ByteString (ByteString)
import qualified Data.ByteString.Lazy as LBS (ByteString)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Ollama.GenerationFields
  ( KeepAlive, Logprob, Logprobs, RequestFormat, ResponseMetadata
  , field, formatField, keepAliveField, optional, optionsField
  , parseLogprobs, parseMetadata, probabilityFields
  )
import Ollama.Internal.CheckedJSON (decodeChecked)
import Ollama.Internal.JSONEndpoint
  (JSONEndpoint, endpointMethod, endpointPath, endpointContentType, endpointSuccessStatus, postJSON)
import Ollama.JSON (CheckedObject)
import Ollama.Model (Model, modelText)

-- | Endpoint metadata for the legacy @POST /api/chat@ codec.
chatEndpoint :: JSONEndpoint
chatEndpoint = postJSON "/api/chat"

-- | HTTP method, origin-relative path and request content type for Chat.
chatMethod, chatPath, chatContentType :: ByteString
chatMethod = endpointMethod chatEndpoint
chatPath = endpointPath chatEndpoint
chatContentType = endpointContentType chatEndpoint

-- | Expected HTTP status for a successful Chat response.
chatSuccessStatus :: Int
chatSuccessStatus = endpointSuccessStatus chatEndpoint

-- | A system, user or assistant message. A user message carries its text
-- and a list of already base64-encoded images.
data ChatMessage
  = SystemMessage Text
  | UserMessage Text [Text]
  | AssistantMessage Text
  deriving (Eq, Show)

-- | A request with an ordered conversation and optional model controls.
-- Set the stream flag to match the response mode the caller will read.
data ChatRequest = ChatRequest
  { chatModel :: Model
  , chatMessages :: [ChatMessage]
  , chatStream :: Bool
  , chatThink :: Maybe Bool
  , chatFormat :: Maybe RequestFormat
  , chatKeepAlive :: Maybe KeepAlive
  , chatOptions :: Maybe CheckedObject
  , chatLogprobs :: Maybe Logprobs
  }

-- | Build a request from a model, ordered messages and a stream flag.
-- All optional controls start unset.
mkChatRequest :: Model -> [ChatMessage] -> Bool -> ChatRequest
mkChatRequest model messages streaming = ChatRequest model messages streaming
  Nothing Nothing Nothing Nothing Nothing

-- | Encode the request body as JSON. Unset controls and empty image lists
-- are omitted.
encodeChatRequest :: ChatRequest -> LBS.ByteString
encodeChatRequest request = Encoding.encodingToLazyByteString $ Encoding.pairs $
  field "model" (modelText (chatModel request))
  <> Encoding.pair "messages" (Encoding.list encodeMessage (chatMessages request))
  <> field "stream" (chatStream request)
  <> optional "think" (chatThink request)
  <> maybe mempty formatField (chatFormat request)
  <> maybe mempty keepAliveField (chatKeepAlive request)
  <> maybe mempty optionsField (chatOptions request)
  <> maybe mempty probabilityFields (chatLogprobs request)
  where
    encodeMessage message = Encoding.pairs $ case message of
      SystemMessage content -> role "system" content
      UserMessage content images -> role "user" content
        <> (if null images then mempty else field "images" images)
      AssistantMessage content -> role "assistant" content
    role :: Text -> Text -> Encoding.Series
    role name = (field "role" name <>) . field "content"

-- | A decoded assistant record or the message from a provider error envelope.
data ChatResponse = ChatReply ChatChunk | ChatProviderError Text
  deriving (Eq, Show)

-- | One assistant record. The legacy decoder rejects nonempty tool calls.
-- The done flag marks the final record and that record can carry content.
data ChatChunk = ChatChunk
  { chatContent :: Text
  , chatThinking :: Maybe Text
  , chatDone :: Bool
  , chatDoneReason :: Maybe Text
  , chatResponseLogprobs :: [Logprob]
  , chatResponseMetadata :: Maybe ResponseMetadata
  }
  deriving (Eq, Show)

-- | Decode one complete JSON object, either a buffered reply or a framed
-- stream record. The flags select log probabilities and terminal metrics
-- in that order. The outer 'Either' reports structural or schema errors.
decodeChatResponse :: Bool -> Bool -> ByteString -> Either String ChatResponse
decodeChatResponse includeLogprobs includeMetrics input = do
  (value, projection) <- decodeChecked (includeLogprobs || includeMetrics) input
  parseEither (parseResponse projection) value
  where
    parseResponse projection = withObject "Ollama chat response" $ \fields ->
      if KeyMap.member "error" fields
        then if any (\key -> KeyMap.member key fields) ["message", "done", "done_reason"]
          then fail "Ollama error object contains chat fields"
          else ChatProviderError <$> fields .: "error"
        else do
          (content, thinking) <- fields .: "message" >>= parseMessage
          done <- fields .: "done"
          reason <- fields .:! "done_reason"
          let numericFields = fromMaybe fields projection
              records = if includeLogprobs then parseLogprobs numericFields else []
              metadata = if includeMetrics && done then Just (parseMetadata numericFields) else Nothing
          pure (ChatReply (ChatChunk content thinking done reason records metadata))

parseMessage :: Value -> Parser (Text, Maybe Text)
parseMessage = withObject "Ollama chat message" $ \fields -> do
  role <- fields .: "role"
  tools <- fields .:! "tool_calls" :: Parser (Maybe [Value])
  if not (maybe True null tools)
    then fail "Unexpected Ollama tool calls"
    else if role == ("assistant" :: Text)
      then (,) <$> fields .: "content" <*> fields .:! "thinking"
      else fail "Expected Ollama assistant message"

-- | The input ended before a successfully decoded terminal Chat record.
data ChatIncomplete = ChatIncomplete
  deriving (Eq, Show)

-- | Require the last successfully decoded record to have @done: true@.
-- An absent record or a progress record is incomplete.
validateChatCompletion :: Maybe ChatChunk -> Either ChatIncomplete ()
validateChatCompletion (Just chunk) | chatDone chunk = Right ()
validateChatCompletion _ = Left ChatIncomplete
