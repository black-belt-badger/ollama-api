{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Direct codecs for web search and fetch. Use 'decodeSearchFor' to check the
-- result count against the original request's ceiling.
module Ollama.Web
  ( searchEndpoint, fetchEndpoint
  , SearchRequest
  , FetchRequest
  , SearchResult (..)
  , FetchResult (..)
  , mkSearchRequest
  , mkFetchRequest
  , encodeSearch
  , encodeFetch
  , searchRequestCodec
  , decodeSearch, decodeSearchFor
  , decodeFetch
  ) where

import Prelude
  ( Bool (False), Either (Left, Right), Eq, Int, Maybe (Just, Nothing), Show, String, elem, fail, fromIntegral, length, map, maybe, not, null
  , otherwise, pure, snd, ($), (<=), (>), (++), (<$>), (<*>)
  )

import Control.Monad (when)
import Data.Aeson (FromJSON (parseJSON), encode, object, withObject, (.:), (.:?), (.=))
import qualified Data.ByteString.Lazy as LBS (ByteString)
import Data.Int (Int64)
import Data.Char (toLower)
import Data.Text (Text)
import qualified Data.Text as Text (null, strip, unpack)
import Ollama.JSON (optionalField)
import Ollama.Reply (FixedFields (..), ReplyDecoder, decodeExclusiveReply, decodeReply)
import Network.URI (URI (uriAuthority, uriScheme), URIAuth (uriRegName, uriUserInfo), parseURI)
import Ollama.Internal.JSONEndpoint (JSONEndpoint, postJSON)

searchEndpoint, fetchEndpoint :: JSONEndpoint
searchEndpoint = postJSON "/api/web_search"
fetchEndpoint = postJSON "/api/web_fetch"

-- | A validated search query with an optional result limit.
data SearchRequest = SearchRequest Text (Maybe Int64)
  deriving (Eq, Show)

-- | A validated absolute HTTP or HTTPS URL for web fetch.
newtype FetchRequest = FetchRequest Text
  deriving (Eq, Show)

-- | Require a nonblank query and accept an explicit limit from 1 through 10.
-- Omitting the limit uses the provider default of five.
mkSearchRequest :: Text -> Maybe Int64 -> Either String SearchRequest
mkSearchRequest query count
  | Text.null (Text.strip query) = Left "--query requires a nonblank search query"
  | maybe False (<= 0) count = Left "--max-results requires a positive count"
  | maybe False (> 10) count = Left "--max-results allows at most 10 results"
  | otherwise = Right (SearchRequest query count)

-- | Require an absolute HTTP or HTTPS URL with a host and no user information.
mkFetchRequest :: Text -> Either String FetchRequest
mkFetchRequest url
  | Just uri <- parseURI (Text.unpack url)
  , map toLower (uriScheme uri) `elem` ["http:", "https:"]
  , Just authority <- uriAuthority uri
  , not (null (uriRegName authority)), null (uriUserInfo authority) = Right (FetchRequest url)
  | otherwise = Left "--url requires an absolute HTTP or HTTPS URL without user information"

encodeSearch :: SearchRequest -> LBS.ByteString
encodeSearch (SearchRequest query count) =
  encode (object (["query" .= query] ++ optionalField "max_results" count))

encodeFetch :: FetchRequest -> LBS.ByteString
encodeFetch (FetchRequest url) = encode (object ["url" .= url])

-- | A search hit with optional title, URL and content, in that order.
data SearchResult = SearchResult (Maybe Text) (Maybe Text) (Maybe Text)
  deriving (Eq, Show)

instance FromJSON SearchResult where
  parseJSON = withObject "web search result" $ \fields ->
    SearchResult <$> fields .:? "title" <*> fields .:? "url" <*> fields .:? "content"

-- | A fetched page with optional title, content and links, in that order.
data FetchResult = FetchResult (Maybe Text) (Maybe Text) (Maybe [Text])
  deriving (Eq, Show)

decodeSearch :: ReplyDecoder [SearchResult]
decodeSearch = decodeSearchWith Nothing

-- | Apply the hosted endpoint's ceiling to a reply for this request.
decodeSearchFor :: SearchRequest -> ReplyDecoder [SearchResult]
decodeSearchFor request = snd (searchRequestCodec request)

-- | Encode a search request and select its response decoder. The decoder
-- captures the effective result limit without retaining the query.
searchRequestCodec :: SearchRequest -> (LBS.ByteString, ReplyDecoder [SearchResult])
searchRequestCodec request@(SearchRequest _ count) =
  (encodeSearch request, decodeSearchWith (Just limit))
  where
    !limit = maybe 5 fromIntegral count

decodeSearchWith :: Maybe Int -> ReplyDecoder [SearchResult]
decodeSearchWith limit = decodeExclusiveReply fields $ \body -> do
  results <- body .: "results"
  when (maybe False (length results >) limit) $
    fail "web search returned more results than requested"
  pure results
  where
    fields = FixedFields [] [("results", FixedFields ["title", "url", "content"] [])]

decodeFetch :: ReplyDecoder FetchResult
decodeFetch = decodeReply (FixedFields ["title", "content", "links"] []) $ \fields ->
  FetchResult <$> fields .:? "title" <*> fields .:? "content" <*> fields .:? "links"
