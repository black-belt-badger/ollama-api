{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Blob digest syntax and status metadata for the configured server.
-- Use "Ollama.Native.Operations" to prepare the request and its response rule.
module Ollama.BlobDigest
  ( BlobDigest
  , parseBlobDigest
  , blobDigestText, blobPath, blobCheckMethod, blobUploadMethod, blobContentType
  , BlobPresence (..), blobPresenceStatuses, BlobUpload (..), blobUploadStatuses
  , BlobResponseError (..), decodeBlobSuccessBody
  ) where

import Data.ByteString (ByteString)
import qualified Data.ByteString as BS (null)
import Data.Text.Encoding (encodeUtf8)
import Data.Char (isHexDigit)
import Data.Text (Text)
import qualified Data.Text as Text (all, append, length, stripPrefix, toLower)
import Prelude (Eq, Show, Either (Left, Right), Int, Maybe (Just), String, (<>), (==), otherwise)

-- | A validated SHA-256 blob digest in canonical wire form.
newtype BlobDigest = BlobDigest Text
  deriving (Eq, Show)

-- | Require the @sha256:@ prefix and 64 hexadecimal digits. Normalize the
-- hexadecimal letters to lowercase.
parseBlobDigest :: Text -> Either String BlobDigest
parseBlobDigest text
  | Just hex <- Text.stripPrefix "sha256:" text
  , Text.length hex == 64
  , Text.all isHexDigit hex = Right (BlobDigest (Text.append "sha256:" (Text.toLower hex)))
  | otherwise = Left "expected sha256: followed by 64 hexadecimal digits"

-- | Read the digest including its @sha256:@ prefix.
blobDigestText :: BlobDigest -> Text
blobDigestText (BlobDigest digest) = digest

blobPath :: BlobDigest -> ByteString
blobPath digest = "/api/blobs/" <> encodeUtf8 (blobDigestText digest)

blobCheckMethod, blobUploadMethod, blobContentType :: ByteString
blobCheckMethod = "HEAD"
blobUploadMethod = "POST"
blobContentType = "application/octet-stream"

-- | Whether the configured server already has the requested blob.
data BlobPresence = BlobPresent | BlobAbsent
  deriving (Eq, Show)

blobPresenceStatuses :: [(Int, BlobPresence)]
blobPresenceStatuses = [(200, BlobPresent), (404, BlobAbsent)]

-- | Whether upload found an existing blob or created it.
data BlobUpload = BlobExisting | BlobCreated
  deriving (Eq, Show)

blobUploadStatuses :: [(Int, BlobUpload)]
blobUploadStatuses = [(200, BlobExisting), (201, BlobCreated)]

data BlobResponseError = UnexpectedBlobBody
  deriving (Eq, Show)

decodeBlobSuccessBody :: ByteString -> Either BlobResponseError ()
decodeBlobSuccessBody bytes
  | BS.null bytes = Right ()
  | otherwise = Left UnexpectedBlobBody
