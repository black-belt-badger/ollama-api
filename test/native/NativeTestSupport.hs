{-# LANGUAGE OverloadedStrings #-}

module NativeTestSupport
  ( checkBodyless, checkGet, checkJSON, checkOnly200
  , fixtureModel, just, malformed, right
  ) where

import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Ollama.Native.Contracts
import Ollama.Native.Operations
import Test.Hspec

checkGet :: (RequestHead, BodyBytes) -> Destination -> RequestIdentity -> ByteString -> ByteString -> Expectation
checkGet request = checkBodyless request "GET"

checkBodyless :: (RequestHead, BodyBytes) -> ByteString -> Destination -> RequestIdentity
  -> ByteString -> ByteString -> Expectation
checkBodyless (request, body) method destination identity path query =
  (requestMethod request, requestPath request, requestQuery request, requestDestination request,
    requestIdentity request, requestContentType request, body)
    `shouldBe` (method, path, query, destination, identity, Nothing, NoBody)

checkOnly200 :: PreparedSingle a -> Expectation
checkOnly200 operation = forM_ [199, 201, 204, 299, 300, 401, 404, 500] $ \status ->
  (const () <$> singleResponse operation status) `shouldBe` Left (UnexpectedStatus status)

checkJSON :: (RequestHead, BodyBytes) -> Destination -> RequestIdentity -> ByteString -> BodyBytes -> Expectation
checkJSON (request, body) destination identity path bytes =
  (requestMethod request, requestPath request, requestQuery request,
    requestDestination request, requestIdentity request, requestContentType request, body)
    `shouldBe` ("POST", path, "", destination, identity, Just "application/json", bytes)

fixtureModel :: IO Model
fixtureModel = just (mkModel "fixture")

right :: Show e => Either e a -> IO a
right = either (fail . show) pure

just :: Maybe a -> IO a
just = maybe (fail "missing fixture value") pure

malformed :: Either ProtocolError a -> Bool
malformed (Left (MalformedResponse _)) = True
malformed _ = False
