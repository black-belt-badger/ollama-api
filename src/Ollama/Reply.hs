{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Shared reply decoders and byte-preserving success projections for direct codecs.
-- The outer error describes decoding or validation and the inner error is provider text.
module Ollama.Reply
  ( Reply, replyBytes, replyValue, replyDocument, replyFields
  , FixedFields (..), fixedMember
  , ReplyDecoder, decodeReply, decodeExclusiveReply, optional, nonnegative
  , WireTime (..), utcTime, parseWireTime
  ) where

import Prelude
  ( Bool (False, True), Either (Left, Right), Eq, Maybe (Just, Nothing), Show, String, any, elem, fail, lookup, maybe
  , otherwise, pure, traverse, ($), (.), (<>), (&&), (>=), (<$>), (=<<)
  )

import Control.Monad (when)
import Data.Aeson (FromJSON (parseJSON), Key, Object, Value, withObject, withText, (.:))
import qualified Data.Aeson.KeyMap as KeyMap (keys, lookup, member)
import Data.Aeson.Types (Parser, parseEither)
import Data.ByteString (ByteString)
import Data.Int (Int64)
import Data.Text (Text)
import qualified Data.Text as Text (isInfixOf, stripSuffix, unpack)
import Data.Time (UTCTime, ZonedTime, zonedTimeToUTC)
import Data.Time.Format.ISO8601 (iso8601ParseM)
import Ollama.Internal.ExactJSON (decodeExact)
import Ollama.Internal.Timestamp (checkLeapSecond, checkUTCOffset, parseUTCLocal)

-- | A successful decoded reply with its original bytes, parsed document and field schema.
data Reply a = Reply ByteString a Value FixedFields
  deriving (Eq, Show)

-- | Return the original response body bytes.
replyBytes :: Reply a -> ByteString
replyBytes (Reply bytes _ _ _) = bytes

-- | Return the operation-specific typed projection.
replyValue :: Reply a -> a
replyValue (Reply _ value _ _) = value

-- | Return the parsed JSON document including provider extension members.
replyDocument :: Reply a -> Value
replyDocument (Reply _ _ document _) = document

-- | Return the known-member schema for interpreting fields in the document.
replyFields :: Reply a -> FixedFields
replyFields (Reply _ _ _ fields) = fields

-- | Decode one complete body or record. @Left@ reports a decoding failure,
-- @Right (Left message)@ reports a provider error, and @Right (Right reply)@
-- carries the typed projection and original bytes.
type ReplyDecoder a = ByteString -> Either String (Either Text (Reply a))

-- Fixed members at each object position. Arrays use the schema of their items.
data FixedFields = FixedFields [Key] [(Key, FixedFields)]
  deriving (Eq, Show)

fixedMember :: FixedFields -> Key -> Maybe FixedFields
fixedMember (FixedFields keys nested) key
  | key `elem` keys = Just (FixedFields [] [])
  | otherwise = lookup key nested

-- | Decode an object, giving a present @error@ member precedence over the
-- success parser. The error member must be a string.
decodeReply :: FixedFields -> (Object -> Parser a) -> ReplyDecoder a
decodeReply = decodeEnvelope False

-- | Require a provider error to stand apart from the known success fields.
-- Unknown extension members may accompany either form.
decodeExclusiveReply :: FixedFields -> (Object -> Parser a) -> ReplyDecoder a
decodeExclusiveReply = decodeEnvelope True

decodeEnvelope :: Bool -> FixedFields -> (Object -> Parser a) -> ReplyDecoder a
decodeEnvelope exclusive fixedFields parseBody bytes = do
  document <- decodeExact bytes
  parseEither (withObject "Ollama response" (parse document)) document
  where
    parse document fields
      | KeyMap.member "error" fields =
          if exclusive && any known (KeyMap.keys fields)
            then fail "Ollama error object contains success fields"
            else Left <$> fields .: "error"
      | otherwise = Right . (\value -> Reply bytes value document fixedFields) <$> parseBody fields
    known key = case fixedMember fixedFields key of
      Just _ -> True
      Nothing -> False

-- A present field must have its documented type, including nested objects.
optional :: FromJSON a => Object -> Key -> Parser (Maybe a)
optional fields key = traverse parseJSON (KeyMap.lookup key fields)

nonnegative :: Int64 -> Parser Int64
nonnegative value
  | value >= 0 = pure value
  | otherwise = fail "expected a nonnegative integer"

-- Retain the provider's spelling alongside the instant used for time math.
data WireTime = WireTime Text UTCTime
  deriving (Eq, Show)

instance FromJSON WireTime where
  parseJSON = withText "UTC timestamp" $ \text -> do
    let utc = maybe text (<> "Z") (Text.stripSuffix "+00:00" text)
        input = Text.unpack utc
    instant <- iso8601ParseM input
    -- Keep the UTC parser's extended format and inspect the local clock before
    -- conversion can normalize a leap second away.
    when (Text.isInfixOf ":60" utc) (checkLeapSecond =<< parseUTCLocal input)
    pure (WireTime text instant)

-- The local server may report its expiry in its local time zone.
parseWireTime :: Text -> Parser WireTime
parseWireTime text =
  case iso8601ParseM (Text.unpack text) of
    Just instant -> pure (WireTime text instant)
    Nothing -> do
      let input = Text.unpack text
      zoned <- iso8601ParseM input :: Parser ZonedTime
      checkUTCOffset input
      pure (WireTime text (zonedTimeToUTC zoned))

utcTime :: WireTime -> UTCTime
utcTime (WireTime _ instant) = instant
