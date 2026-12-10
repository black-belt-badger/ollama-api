{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

module Ollama.Internal.NativeInference
  ( encodeChat, encodeGenerate, decodeChat, decodeGenerate, decodeChatReply, decodeGenerateReply
  ) where

import Control.Monad (when)
import Data.Aeson (Key, Object, Value, withObject, (.:), (.:!))
import Data.Aeson.Decoding.ByteString (bsToTokens)
import Data.Aeson.Decoding.Tokens (Tokens (TkText))
import qualified Data.Aeson.Encoding as Encoding (Encoding, Series, encodingToLazyByteString, list, pair, pairs)
import qualified Data.Aeson.KeyMap as KeyMap (member)
import Data.Aeson.Types (Parser, parseEither)
import Data.ByteString (ByteString)
import qualified Data.ByteString as BS (copy, drop, length, take)
import qualified Data.ByteString.Base64 as Base64 (encode)
import qualified Data.ByteString.Char8 as Char8 (dropWhile, uncons)
import qualified Data.ByteString.Lazy as LBS (ByteString)
import Data.Int (Int64)
import Data.Maybe (fromMaybe)
import Data.Scientific (coefficient, toRealFloat)
import Data.Text (Text)
import Data.Text.Encoding (decodeUtf8)
import Numeric.Natural (Natural)
import Ollama.GenerationFields (Logprobs (..), field, formatField, keepAliveField, optional, optionsField, probabilityFields)
import Ollama.Internal.CheckedJSON (checkStructure)
import Ollama.Internal.ExactJSON (decodeExact)
import Ollama.Internal.Timestamp (parseInferenceTimestamp)
import Ollama.JSON (jsonSpace, objectEncoding, validateObject)
import Ollama.Native.Contracts
  ( ChatInput, ChatOptions (..), ChatPart (..), GenerateInput, GenerateOptions (..), GeneratePart (..)
  , InferenceControls (..), InferenceOptions (..), InferenceReply (..)
  , Logprob (..), Message (..), Metrics (..), NativeToolDefinition (..), NativeToolFunction (..)
  , NonEmptyText, ProtocolError (..)
  , Role (..), ThinkSetting (..), TokenProbability (..), ToolCall (..), ToolDefinition (..), ToolResultRef (..)
  , chatInputFields, generateInputFields, modelText, nonEmptyTextValue
  )
import qualified Ollama.Reply as Reply (nonnegative, optional)
import Prelude
  ( Bool (False, True), Double, Either (Left, Right), Int, Maybe (Just, Nothing), String
  , any, either, fail, foldMap, isInfinite, length, map, maybe, mempty, not, otherwise, pure
  , reverse, toInteger, traverse, zip
  , ($), (&&), (||), (.), (==), (>), (-), (<>), (<$>), (<*>), (=<<), (>>=)
  )

encodeChat :: Bool -> InferenceControls -> Maybe [NativeToolDefinition] -> ChatInput -> LBS.ByteString
encodeChat streaming controls tools input = jsonObject $
  field "model" (modelText model)
  <> Encoding.pair "messages" (Encoding.list encodeMessage messages)
  <> field "stream" streaming
  <> foldMap thinkField (inferenceThinking inference)
  <> encodeInferenceOptions inference
  <> maybe (arrayField "tools" encodeTool (chatTools options))
       (Encoding.pair "tools" . Encoding.list encodeNativeTool) tools
  <> encodeControls controls
  where
    (model, messages, options) = chatInputFields input
    inference = chatInferenceOptions options

encodeGenerate :: Bool -> InferenceControls -> Maybe NonEmptyText -> Maybe [Int64] -> GenerateInput -> LBS.ByteString
encodeGenerate streaming controls template context input = jsonObject $
  field "model" (modelText model)
  <> field "prompt" prompt
  <> optional "suffix" (generateSuffix options)
  <> encodeImages (generateImages options)
  <> (if generateRaw options == Just True then mempty else field "system" system)
  <> foldMap thinkField (inferenceThinking inference)
  <> field "stream" streaming
  <> optional "raw" (generateRaw options)
  <> encodeInferenceOptions inference
  <> encodeControls controls
  <> optional "template" (nonEmptyTextValue <$> template)
  <> optional "context" context
  where
    (model, prompt, system, options) = generateInputFields input
    inference = generateInferenceOptions options

encodeControls :: InferenceControls -> Encoding.Series
encodeControls controls =
  optional "runner" (nonEmptyTextValue <$> inferenceRunner controls)
  <> optional "truncate" (inferenceTruncate controls)
  <> optional "shift" (inferenceShift controls)

jsonObject :: Encoding.Series -> LBS.ByteString
jsonObject = Encoding.encodingToLazyByteString . Encoding.pairs

encodeInferenceOptions :: InferenceOptions -> Encoding.Series
encodeInferenceOptions options =
  foldMap formatField (inferenceFormat options)
  <> foldMap keepAliveField (inferenceKeepAlive options)
  <> foldMap optionsField (inferenceModelOptions options)
  <> foldMap probabilityFields (inferenceLogprobs options)

thinkField :: ThinkSetting -> Encoding.Series
thinkField UseModelDefault = field "think" (Nothing :: Maybe Bool)
thinkField (ThinkEnabled enabled) = field "think" enabled
thinkField (ThinkAt level) = field "think" (nonEmptyTextValue level)

encodeMessage :: Message -> Encoding.Encoding
encodeMessage message = Encoding.pairs $
  field "role" (roleText (messageRole message))
  <> field "content" (messageContent message)
  <> optional "thinking" (messageThinking message)
  <> encodeImages (messageImages message)
  <> arrayField "tool_calls" encodeToolCall (messageToolCalls message)
  <> foldMap encodeToolResult (messageToolResult message)
  where
    encodeToolResult ref = optional "tool_name" (resultToolName ref) <> optional "tool_call_id" (resultToolCallId ref)

encodeImages :: [ByteString] -> Encoding.Series
encodeImages [] = mempty
encodeImages images = field "images" (map (decodeUtf8 . Base64.encode) images)

arrayField :: Key -> (a -> Encoding.Encoding) -> [a] -> Encoding.Series
arrayField _ _ [] = mempty
arrayField key encode items = Encoding.pair key (Encoding.list encode items)

roleText :: Role -> Text
roleText System = "system"
roleText User = "user"
roleText Assistant = "assistant"
roleText Tool = "tool"
roleText (OtherRole role) = role

parseRole :: Text -> Role
parseRole "system" = System
parseRole "user" = User
parseRole "assistant" = Assistant
parseRole "tool" = Tool
parseRole role = OtherRole role

encodeTool :: ToolDefinition -> Encoding.Encoding
encodeTool tool = encodeNativeTool (NativeToolDefinition "function" Nothing (Just function))
  where
    function = NativeToolFunction (Just (nonEmptyTextValue (toolName tool)))
      (toolDescription tool) (Just (toolParameters tool))

encodeNativeTool :: NativeToolDefinition -> Encoding.Encoding
encodeNativeTool declaration = Encoding.pairs $
  field "type" (nativeToolType declaration)
  <> optional "items" (nativeToolItems declaration)
  <> foldMap encodeNativeToolFunction (nativeToolFunction declaration)

encodeNativeToolFunction :: NativeToolFunction -> Encoding.Series
encodeNativeToolFunction function = Encoding.pair "function" (Encoding.pairs $
  optional "name" (nativeToolFunctionName function)
  <> optional "description" (nativeToolFunctionDescription function)
  <> foldMap (Encoding.pair "parameters" . objectEncoding) (nativeToolFunctionParameters function))

encodeToolCall :: ToolCall -> Encoding.Encoding
encodeToolCall call = Encoding.pairs $
  optional "id" (toolCallId call)
  <> Encoding.pair "function" (Encoding.pairs $
    optional "index" (toolCallIndex call)
    <> field "name" (toolCallName call)
    <> Encoding.pair "arguments" (objectEncoding (toolCallArguments call)))

decodeChat :: Bool -> Maybe Logprobs -> ByteString -> Either ProtocolError (ChatPart, Maybe Metrics)
decodeChat = decodeChatWith [] (\_ -> pure)

decodeChatReply :: Bool -> Maybe Logprobs -> ByteString -> Either ProtocolError (InferenceReply ChatPart, Maybe Metrics)
decodeChatReply = decodeChatWith remoteKeys parseRemote

decodeChatWith :: [Key] -> (Object -> ChatPart -> Parser a) -> Bool -> Maybe Logprobs -> ByteString
  -> Either ProtocolError (a, Maybe Metrics)
decodeChatWith extraKeys project allowMissingMessage includeLogprobs bytes =
  decodeInference (["message", "model", "created_at"] <> successKeys <> extraKeys) parseResponse bytes
  where
    parseResponse fields = do
      done <- fields .: "done"
      part <- project fields =<< parsePart fields done
      metrics <- parseMetrics fields
      pure (part, if done then Just metrics else Nothing)
    parsePart fields done = do
      probabilities <- responseLogprobs includeLogprobs fields
      if allowMissingMessage && done && not (KeyMap.member "message" fields)
        then pure (ChatPart Assistant "" Nothing [] Nothing probabilities)
        else fields .: "message" >>= withObject "chat message" (parseMessage probabilities)
    parseMessage probabilities fields = ChatPart
      <$> (parseRole <$> fields .: "role")
      <*> (fromMaybe "" <$> fields .:! "content")
      <*> fields .:! "thinking"
      <*> parseToolCalls (requiredMember "message" bytes) fields
      <*> parseToolResult fields
      <*> pure probabilities

decodeGenerate :: Maybe Logprobs -> ByteString -> Either ProtocolError (GeneratePart, Maybe Metrics)
decodeGenerate = decodeGenerateWith [] (\_ -> pure) (\_ -> pure)

decodeGenerateReply :: Maybe Logprobs -> ByteString
  -> Either ProtocolError (InferenceReply GeneratePart, Maybe (Metrics, Maybe [Int64]))
decodeGenerateReply = decodeGenerateWith remoteKeys parseRemote $ \fields metrics ->
  (,) metrics <$> Reply.optional fields "context"

decodeGenerateWith :: [Key] -> (Object -> GeneratePart -> Parser a) -> (Object -> Metrics -> Parser terminal)
  -> Maybe Logprobs -> ByteString -> Either ProtocolError (a, Maybe terminal)
decodeGenerateWith extraKeys project complete includeLogprobs bytes =
  -- Model and creation time may accompany an error as envelope context.
  decodeInference (["response", "thinking", "tool_calls", "context"] <> successKeys <> extraKeys) parseResponse bytes
  where
    parseResponse fields = do
      done <- fields .: "done"
      part <- project fields =<< parsePart fields done
      metrics <- parseMetrics fields
      terminal <- if done then Just <$> complete fields metrics else pure Nothing
      pure (part, terminal)
    parsePart fields done = GeneratePart
      -- The prepared API has always accepted omitted text on terminal records.
      <$> (if done then fromMaybe "" <$> fields .:! "response" else fields .: "response")
      <*> fields .:! "thinking"
      <*> parseToolCalls (Right bytes) fields
      <*> responseLogprobs includeLogprobs fields

remoteKeys :: [Key]
remoteKeys = ["remote_model", "remote_host"]

parseRemote :: Object -> a -> Parser (InferenceReply a)
parseRemote fields part = InferenceReply part
  <$> fields .:! "model" <*> fields .:! "created_at"
  <*> fields .:! "remote_model" <*> fields .:! "remote_host"

decodeInference :: [Key] -> (Object -> Parser a) -> ByteString -> Either ProtocolError a
decodeInference conflictingKeys parseSuccess bytes = do
  value <- malformed (decodeExact bytes)
  result <- malformed (parseEither (withObject "inference response" parseResponse) value)
  either (Left . ProviderError) Right result
  where
    parseResponse fields
      | KeyMap.member "error" fields =
          if any (\key -> KeyMap.member key fields) conflictingKeys
            then fail "Ollama error object contains inference fields"
            else Left <$> fields .: "error"
      | otherwise = Right <$> parseSuccess fields
    malformed = either (Left . MalformedResponse) Right

successKeys :: [Key]
successKeys =
  [ "done", "done_reason", "logprobs", "total_duration", "load_duration"
  , "prompt_eval_count", "prompt_eval_cached_count", "prompt_eval_duration", "eval_count", "eval_duration"
  ]

parseMetrics :: Object -> Parser Metrics
parseMetrics fields = Metrics
  <$> fields .:! "model"
  <*> (traverse parseInferenceTimestamp =<< fields .:! "created_at")
  <*> fields .:! "done_reason"
  <*> nonnegative "total_duration"
  <*> nonnegative "load_duration"
  <*> nonnegative "prompt_eval_count"
  <*> nonnegative "prompt_eval_cached_count"
  <*> nonnegative "prompt_eval_duration"
  <*> nonnegative "eval_count"
  <*> nonnegative "eval_duration"
  where
    nonnegative key = traverse Reply.nonnegative =<< Reply.optional fields key

responseLogprobs :: Maybe Logprobs -> Object -> Parser [Logprob]
responseLogprobs Nothing _ = pure []
responseLogprobs (Just (Logprobs requestedCount)) fields =
  traverse (withObject "token logprobs" parseLogprob) =<< listField fields "logprobs"
  where
    parseLogprob record = do
      generated <- token record
      alternatives <- traverse (withObject "alternative token" token) =<< listField record "top_logprobs"
      when (exceedsRequest requestedCount (length alternatives)) $
        fail "top_logprobs contains more alternatives than requested"
      pure (Logprob generated alternatives)
    exceedsRequest :: Maybe Natural -> Int -> Bool
    exceedsRequest count actual = maybe False (\limit -> toInteger actual > toInteger limit) count
    token record = do
      text <- record .: "token"
      probability <- record .: "logprob"
      if coefficient probability > 0 || isInfinite (toRealFloat probability :: Double)
        then fail "expected a finite nonpositive log probability"
        else TokenProbability text probability <$> record .:! "bytes"

listField :: Object -> Key -> Parser [Value]
listField fields key = fromMaybe [] <$> fields .:! key

parseToolResult :: Object -> Parser (Maybe ToolResultRef)
parseToolResult fields = do
  name <- fields .:! "tool_name"
  callId <- fields .:! "tool_call_id"
  case (name, callId) of
    (Nothing, Nothing) -> pure Nothing
    _ -> pure (Just (ToolResultRef name callId))

parseToolCalls :: Either String ByteString -> Object -> Parser [ToolCall]
parseToolCalls raw fields
  | KeyMap.member "tool_calls" fields = do
      calls <- either fail pure (raw >>= requiredMember "tool_calls" >>= rawArrayItems)
      values <- fields .: "tool_calls"
      traverse (\(bytes, value) -> parseToolCall bytes value) (zip calls values)
  | otherwise = pure []

parseToolCall :: ByteString -> Value -> Parser ToolCall
parseToolCall bytes = parseCall
  where
    parseCall = withObject "tool call" $ \fields -> do
      callId <- fields .:! "id"
      fields .: "function" >>= withObject "tool function" (parseFunction callId)
    parseFunction callId fields = do
      index <- fields .:! "index"
      name <- fields .: "name"
      arguments <- either fail pure $ do
        function <- requiredMember "function" bytes
        raw <- requiredMember "arguments" function
        validateObject (BS.copy raw)
      pure (ToolCall callId index name arguments)

requiredMember :: Text -> ByteString -> Either String ByteString
requiredMember key input = rawMember key input >>= maybe (Left "missing expected JSON member") Right

-- The record has already passed checked JSON decoding. Walk the original
-- slices to keep argument order and numeric spelling through chat history.
rawMember :: Text -> ByteString -> Either String (Maybe ByteString)
rawMember wanted bytes = case Char8.uncons (skipSpace bytes) of
  Just ('{', fields) -> findMember fields
  _ -> Left "expected an object"
  where
    findMember fields
      | Just ('}', _) <- Char8.uncons (skipSpace fields) = Right Nothing
      | TkText key afterKey <- bsToTokens (skipSpace fields) = do
          let value = skipSpace (BS.drop 1 (skipSpace afterKey))
          suffix <- checkStructure (bsToTokens value)
          if key == wanted
            then Right (Just (rawSlice value suffix))
            else case Char8.uncons (skipSpace suffix) of
              Just (',', next) -> findMember next
              _ -> Right Nothing
      | otherwise = Left "expected an object member"

rawArrayItems :: ByteString -> Either String [ByteString]
rawArrayItems bytes = case Char8.uncons (skipSpace bytes) of
  Just ('[', items) -> walk [] items
  _ -> Left "expected a tool call array"
  where
    walk found bytesLeft = case Char8.uncons item of
      Just (']', _) -> Right (reverse found)
      _ -> do
        suffix <- checkStructure (bsToTokens item)
        let raw = rawSlice item suffix
        case Char8.uncons (skipSpace suffix) of
          Just (',', next) -> walk (raw : found) next
          Just (']', _) -> Right (reverse (raw : found))
          _ -> Left "expected a tool call array delimiter"
      where
        item = skipSpace bytesLeft

skipSpace :: ByteString -> ByteString
skipSpace = Char8.dropWhile jsonSpace

rawSlice :: ByteString -> ByteString -> ByteString
rawSlice start suffix = BS.take (BS.length start - BS.length suffix) start
