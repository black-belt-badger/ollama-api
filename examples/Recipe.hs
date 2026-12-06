{-# LANGUAGE OverloadedStrings #-}

module Recipe
  ( Recipe, ExpectedRequest, single, streamed, upload, showRequest
  , json, local, noBody, checked, require, expect, verified
  ) where

import Data.ByteString (ByteString)
import qualified Data.ByteString.Char8 as BS
import qualified Data.ByteString.Lazy as LBS
import qualified Data.ByteString.Lazy.Char8 as LBS8
import Ollama.Native.Contracts
import Ollama.Native.Framing (positiveByteCount)
import Ollama.Native.Operations
import QuickstartCheck (SingleFailure (..), interpretSingle)
import StreamExample (collectStream, readStream)

type Recipe = (String, Either String [String])

type ExpectedHead =
  (ByteString, ByteString, ByteString, Destination, RequestIdentity, Maybe ByteString)

type ExpectedRequest = (ExpectedHead, BodyBytes)

json :: ByteString -> Destination -> RequestIdentity -> LBS.ByteString -> ExpectedRequest
json path destination identity bytes =
  (("POST", path, "", destination, identity, Just "application/json"), JSONBytes bytes)

local :: ByteString -> LBS.ByteString -> ExpectedRequest
local path = json path ConfiguredServer ConfiguredByExecutor

noBody :: ByteString -> ByteString -> Destination -> RequestIdentity -> ByteString -> ExpectedRequest
noBody method path destination identity query =
  ((method, path, query, destination, identity, Nothing), NoBody)

checkRequest :: ExpectedRequest -> (RequestHead, BodyBytes) -> Either String ()
checkRequest expected (request, bytes) =
  expect "Prepared request" expected (requestFields request, bytes)

requestFields :: RequestHead -> ExpectedHead
requestFields request =
  (requestMethod request, requestPath request, requestQuery request, requestDestination request,
   requestIdentity request, requestContentType request)

showRequest :: (RequestHead, BodyBytes) -> [String]
showRequest (request, bytes) = showHead request ++
  [ "Body " ++ case bytes of
      NoBody -> "(absent)"
      JSONBytes body -> LBS8.unpack body
  ]

showHead :: RequestHead -> [String]
showHead request =
  [ "Request " ++ BS.unpack (requestMethod request <> " " <> requestPath request <> query)
  , "Destination " ++ show (requestDestination request) ++ ", identity " ++ show (requestIdentity request)
  , "Content-Type " ++ maybe "(none)" BS.unpack (requestContentType request)
  ]
  where
    query = if BS.null (requestQuery request) then "" else "?" <> requestQuery request

runSingle :: PreparedSingle a -> Int -> ByteString -> Either String a
runSingle prepared status raw =
  case interpretSingle prepared status raw of
    Left (StatusRejected problem) -> Left ("HTTP status: " ++ show problem)
    Left (BodyRejected problem) -> Left ("Response body: " ++ show problem)
    Right value -> Right value

single :: (Eq b, Show b) => ExpectedRequest -> PreparedSingle a -> Int -> ByteString
  -> (a -> b) -> b -> Either String [String]
single expected prepared status raw project result = do
  let request = singleRequest prepared
  checkRequest expected request
  value <- project <$> runSingle prepared status raw
  expect "Result" result value
  pure (showRequest request ++ [showResponse status raw, "Result " ++ show value])

streamed :: (Eq b, Show b) => ExpectedRequest -> PreparedStream part final -> Int -> [ByteString]
  -> ([part] -> final -> b) -> b -> Either String [String]
streamed expected prepared status chunks project result = do
  let request = streamRequest prepared
  checkRequest expected request
  limit <- require "positive frame limit" (positiveByteCount 128)
  decode <- checked "HTTP status" (streamResponse prepared status)
  (parts, final) <- checked "Stream" (collectStream (readStream limit decode chunks))
  let value = project parts final
  expect "Result" result value
  pure (showRequest request ++ [showResponse status (BS.concat chunks), "Result " ++ show value])

upload :: ByteString -> BlobDigest -> PreparedUpload BlobUpload -> Either String [String]
upload path digest prepared = do
  let (request, expectedDigest) = uploadRequest prepared
  expect "Prepared upload"
    ("POST", path, "", ConfiguredServer, ConfiguredByExecutor, Just "application/octet-stream")
    (requestFields request)
  expect "Expected digest" digest expectedDigest
  rule <- checked "HTTP status" (uploadResponse prepared 201)
  result <- checked "Response body" (interpretBody rule "")
  expect "Result" BlobCreated result
  pure (showHead request ++
    ["Body supplied by caller, expected digest " ++ show (blobDigestText expectedDigest),
     showResponse 201 "", "Result " ++ show result])

showResponse :: Int -> ByteString -> String
showResponse status bytes =
  "Fixture " ++ show status ++ " " ++ if BS.null bytes then "(empty)" else BS.unpack bytes

checked :: Show e => String -> Either e a -> Either String a
checked label result = case result of
  Left problem -> Left (label ++ ": " ++ show problem)
  Right value -> Right value

require :: String -> Maybe a -> Either String a
require label = maybe (Left ("Invalid fixture: " ++ label)) Right

expect :: (Eq a, Show a) => String -> a -> a -> Either String ()
expect label expected actual
  | expected == actual = Right ()
  | otherwise = Left (label ++ ": expected " ++ show expected ++ ", got " ++ show actual)

verified :: (Eq a, Show a) => a -> a -> Either String [String]
verified expected actual = do
  expect "Result" expected actual
  pure ["Result " ++ show actual]
