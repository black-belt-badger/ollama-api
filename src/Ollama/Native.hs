{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Direct version, copy, create and transfer codecs for the configured server.
-- For transfers, use 'completeProgress' to check for terminal success.
module Ollama.Native
  ( versionEndpoint, copyEndpoint, createEndpoint
  , ServerVersion (..)
  , CopyRequest (..)
  , CopyStatus (..)
  , encodeCopy
  , decodeCopy
  , decodeVersion
  , Transfer (..)
  , CreateConfig
  , parseCreateConfig
  , Progress (..)
  , decodeProgress
  , encodeCreate
  , encodeTransfer
  , completeProgress
  , transferEndpoint
  ) where

import Prelude
  ( Bool (False, True), Either (Left, Right), Eq, Maybe (Just, Nothing), Show, String, any, const, either, elem, fail, lookup, not, null
  , fmap, id, mapM_, mod, otherwise, pure, show, traverse, ($), (.), (++), (-), (<>), (==), (/=), (&&), (||)
  , (>), (>=), (<=), (<$), (<$>), (=<<)
  )

import Control.Monad (foldM, when)
import Data.Aeson (Encoding, Key, Object, Value (Array, Object, String), encode, object, toEncoding, withArray, withObject, withText, (.:), (.=))
import qualified Data.Aeson.Key as Key (toText)
import qualified Data.Aeson.KeyMap as KeyMap (keys, lookup, mapMaybe, member, null, size, toList, traverseWithKey)
import Data.Aeson.Types (JSONPathElement (Key), Parser, parseJSON, (<?>))
import Data.ByteString (ByteString)
import qualified Data.ByteString as BS (drop, dropEnd, null)
import qualified Data.ByteString.Char8 as Char8 (all, readInt64)
import qualified Data.ByteString.Lazy as LBS (ByteString, fromStrict, length, take)
import Data.Foldable (traverse_)
import Data.Int (Int64)
import Data.Text (Text)
import qualified Data.Text as Text (any, filter, length, null, span, splitOn, strip, toCaseFold)
import Ollama.Internal.ExactJSON (JSONStep (..), rewriteExactObject, validateWireValues)
import Ollama.JSON (jsonSpace, optionalField)
import Ollama.BlobDigest (blobDigestText, parseBlobDigest)
import Ollama.Reply (FixedFields (..), Reply, ReplyDecoder, decodeReply, nonnegative, optional)
import Ollama.Model (Model, modelText)
import Ollama.Internal.JSONEndpoint (JSONEndpoint, getJSON, postJSON)

versionEndpoint, copyEndpoint, createEndpoint :: JSONEndpoint
versionEndpoint = getJSON "/api/version"
copyEndpoint = postJSON "/api/copy"
createEndpoint = postJSON "/api/create"

-- | Version text reported by the configured server.
newtype ServerVersion = ServerVersion Text
  deriving (Eq, Show)

decodeVersion :: ReplyDecoder ServerVersion
decodeVersion = decodeReply (FixedFields ["version"] []) (fmap ServerVersion . (.: "version"))

-- | Copy a model from the first identifier to the second.
data CopyRequest = CopyRequest Model Model
  deriving (Eq, Show)

-- | Status text returned when a successful copy includes a JSON body.
newtype CopyStatus = CopyStatus Text
  deriving (Eq, Show)

encodeCopy :: CopyRequest -> LBS.ByteString
encodeCopy (CopyRequest source destination) =
  encode (object ["source" .= modelText source, "destination" .= modelText destination])

decodeCopy :: ByteString -> Either String (Either Text (Maybe (Reply CopyStatus)))
decodeCopy bytes
  | BS.null bytes = Right (Right Nothing)
  | otherwise = fmap (fmap Just) (decodeReply fields (fmap CopyStatus . (.: "status")) bytes)
  where
    fields = FixedFields ["status"] []

data Transfer = Pull | Push
  deriving (Eq, Show)

-- | One lifecycle record for creation, pull or push. Byte counters may be
-- absent and the status @success@ marks completion.
data Progress = Progress
  { progressStatus :: Text
    -- ^ Provider progress label, such as @success@.
  , progressDigest :: Maybe Text
    -- ^ Provider digest text, when reported for this record.
  , progressTotal :: Maybe Int64
    -- ^ Total bytes for the reported transfer, when supplied.
  , progressCompleted :: Maybe Int64
    -- ^ Bytes transferred so far, when supplied.
  }
  deriving (Eq, Show)

decodeProgress :: ReplyDecoder Progress
decodeProgress = decodeReply (FixedFields ["status", "digest", "total", "completed"] []) $ \fields -> do
  status <- fields .: "status"
  when (Text.null (Text.strip status)) (fail "missing lifecycle status")
  digest <- optional fields "digest"
  total <- traverse nonnegative =<< optional fields "total"
  completed <- traverse nonnegative =<< optional fields "completed"
  case (total, completed) of
    (Just maximumBytes, Just transferred) | transferred > maximumBytes ->
      fail "lifecycle completed exceeds total"
    _ -> pure (Progress status digest total completed)

completeProgress :: Progress -> Bool
completeProgress = (== "success") . progressStatus

transferEndpoint :: Transfer -> JSONEndpoint
transferEndpoint Pull = postJSON "/api/pull"
transferEndpoint Push = postJSON "/api/push"

encodeTransfer :: Model -> Maybe Bool -> Bool -> LBS.ByteString
encodeTransfer model streaming insecure =
  encode $ object $ ["model" .= modelText model]
    ++ optionalField "stream" streaming ++ ["insecure" .= True | insecure]

-- | Validated options for model creation. The request builder supplies the
-- model and stream flag separately.
newtype CreateConfig = CreateConfig ByteString
  deriving (Eq, Show)

-- | Validate a JSON object of creation options. File paths and digest maps
-- are checked and digests are canonicalized. Other accepted values preserve
-- their original JSON representation, including nested number spellings.
parseCreateConfig :: ByteString -> Either String CreateConfig
parseCreateConfig bytes = do
  checked <- rewriteExactObject validate bytes
  validateWireValues indexPath validateIndex checked
  let interior = BS.dropEnd 1 (BS.drop 1 checked)
  pure (CreateConfig (if Char8.all jsonSpace interior then "" else interior))
  where
    validate fields = do
      encodings <- KeyMap.traverseWithKey validateOption fields
      validateCreateCombination fields
      pure (KeyMap.mapMaybe id encodings)

validateCreateCombination :: Object -> Parser ()
validateCreateCombination fields = do
  when (nonempty "draft_quantize" && not (nonempty "draft_files")) $
    fail "draft_quantize requires nonempty draft_files"
  -- The provider checks lengths for strings and containers, but checks only
  -- presence for license (including an empty string or array).
  when (nonempty "list" && (KeyMap.member "license" fields || any activeOption (KeyMap.keys fields))) $
    fail "manifest list creation cannot be combined with model creation options"
  where
    activeOption key = key /= "list" && nonempty key
    nonempty key = case KeyMap.lookup key fields of
      Just (String text) -> not (Text.null text)
      Just (Object objectFields) -> not (KeyMap.null objectFields)
      Just (Array items) -> not (null items)
      _ -> False

validateOption :: Key -> Value -> Parser (Maybe Encoding)
validateOption key value
  | key `elem` strings = unchanged (withText "creation option" (const (pure ())) value)
  | key `elem` ["files", "draft_files"] = Just . toEncoding <$> fileReferences
  | key `elem` ["parameters", "info"] = unchanged (withObject "creation options" (const (pure ())) value)
  | key `elem` ["capabilities", "list"] = unchanged stringList
  | key == "license" = case value of
      String _ -> pure Nothing
      _ -> unchanged stringList
  | key == "messages" = unchanged (withArray "creation messages" (mapM_ validateMessage) value)
  | otherwise = fail ("unsupported creation option " ++ show key)
  where
    strings = ["from", "template", "system", "quantize", "draft_quantize", "renderer", "parser", "requires", "remote_host"]
    unchanged result = Nothing <$ result
    stringList = parseJSON value :: Parser [Text]
    fileReferences = withObject "blob references" validateFiles value
    validateFiles files = do
      when (KeyMap.size files > 1024) (fail "creation file map exceeds 1024 entries")
      KeyMap.traverseWithKey validateFile files
    validateFile name digest = do
      let path = Key.toText name
          invalidSegment segment = segment `elem` ["", ".", ".."]
      when (Text.any (\c -> c == '\\' || c == ':') path || any invalidSegment (Text.splitOn "/" path)) $
        fail "invalid creation file path"
      canonicalDigest digest
    canonicalDigest = withText "blob digest" (either fail (pure . blobDigestText) . parseBlobDigest)

validateMessage :: Value -> Parser ()
validateMessage = withObject "creation message" $ \fields -> do
  _ <- fields .: "role" :: Parser Text
  validateStruct
    [ ("role", stringField), ("content", stringField), ("thinking", stringField)
    , ("tool_name", stringField), ("tool_call_id", stringField)
    , ("images", withArray "creation images" (traverse_ (withText "image data" validateImage)))
    , ("tool_calls", withArray "creation tool calls" (traverse_ validateToolCall))
    ] fields

validateToolCall :: Value -> Parser ()
validateToolCall = withObject "creation tool call" $ validateStruct
  [ ("id", stringField), ("function", withObject "tool call function" validateFunction) ]
  where
    validateFunction = validateStruct
      [ ("name", stringField)
      , ("arguments", withObject "tool call arguments" (const (pure ())))
      -- The original index token is checked separately, before it can be
      -- normalized by Aeson (for example 1e0 cannot bind to a Go integer).
      , ("index", const (pure ()))
      ]

validateStruct :: [(Text, Value -> Parser ())] -> Object -> Parser ()
validateStruct rules fields = do
  _ <- foldM check [] (KeyMap.toList fields)
  pure ()
  where
    check seen (key, value) =
      case lookup name rules of
        Nothing -> pure seen
        Just validate -> do
          when (name `elem` seen) (fail "case-insensitive creation field collision" <?> Key key)
          validate value <?> Key key
          pure (name : seen)
      where
        name = foldField key

-- Go's struct decoder also binds case-insensitive spellings of field names.
foldField :: Key -> Text
foldField = Text.toCaseFold . Key.toText

stringField :: Value -> Parser ()
stringField = withText "string" (const (pure ()))

indexPath :: [JSONStep]
indexPath = [Member (== "messages"), Elements, field "tool_calls", Elements, field "function", field "index"]
  where
    field name = Member ((== name) . foldField)

validateIndex :: ByteString -> Either String ()
validateIndex bytes = case Char8.readInt64 bytes of
  Just (_, rest) | BS.null rest -> Right ()
  _ -> Left "creation tool-call function index must be a signed 64-bit JSON integer"

-- Go's standard base64 decoder ignores CR and LF and permits empty data.
-- Verify the alphabet and final quartet without allocating decoded image bytes.
validateImage :: Text -> Parser ()
validateImage text = when (quartet /= expectedQuartet) (fail "invalid base64 creation image")
  where
    (digits, padding) = Text.span base64Digit (Text.filter (\c -> c /= '\r' && c /= '\n') text)
    quartet = Text.length digits `mod` 4
    expectedQuartet = case padding of
      "" -> 0
      "=" -> 3
      "==" -> 2
      _ -> -1
    base64Digit c = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
      || (c >= '0' && c <= '9') || c == '+' || c == '/'

encodeCreate :: Model -> Maybe Bool -> CreateConfig -> LBS.ByteString
encodeCreate model streaming (CreateConfig fields)
  | BS.null fields = header
  | otherwise = LBS.take (LBS.length header - 1) header <> "," <> LBS.fromStrict fields <> "}"
  where
    header = encode (object (["model" .= modelText model] ++ optionalField "stream" streaming))
