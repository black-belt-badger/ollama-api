{-# LANGUAGE OverloadedStrings #-}

module ExampleSpec (spec) where

import Control.Monad (forM_)
import Data.ByteString (ByteString)
import qualified Data.ByteString as BS
import EndpointRecipes (endpointRecipes)
import ModuleExamples (moduleRecipes)
import Ollama.Native.Contracts
  ( CopyRequest (..), ProtocolError (..), UnexpectedStatus (..),
    chatContent, chatMetrics, evalCount, finalMessage, mkModel )
import Ollama.Native.Framing (FrameError (RecordTooLarge), positiveByteCount)
import Ollama.Native.Operations
  (prepareCopy, prepareMe, prepareTagsHead, streamResponse)
import QuickstartCheck (SingleFailure (..), helloFixture, helloReply, helloRequest, interpretSingle)
import Recipe (checked, require)
import StreamExample
import Test.Hspec
import Test.Hspec.QuickCheck (prop)
import qualified Test.QuickCheck as QC

spec :: Spec
spec = describe "shipped offline examples" $ do
  forM_ (endpointRecipes ++ moduleRecipes) $ \(name, recipe) ->
    it name $ either expectationFailure (const (pure ())) recipe

  describe "the buffered single-response helper" $ do
    it "reads Hello! and rejects an unaccepted Chat status before touching the body" $ do
      request <- either fail pure (require "model name" helloRequest)
      helloReply request 200 helloFixture `shouldBe` Right "Hello!"
      (() <$ interpretSingle request 404 (error "body evaluated after status rejection"))
        `shouldBe` Left (StatusRejected (UnexpectedStatus 404))
      (() <$ interpretSingle request 200 "") `shouldBe` Left (BodyRejected MissingBody)

    it "reports a nonempty invalid body after accepting the status" $ do
      request <- either fail pure (require "model name" helloRequest)
      helloReply request 200 "not JSON" `shouldSatisfy` \outcome -> case outcome of
        Left (BodyRejected (MalformedResponse _)) -> True
        _ -> False

    it "interprets an accepted account error status with the redacted body decoder" $
      interpretSingle prepareMe 401
        "{\"error\":\"synthetic-secret\",\"signin_url\":\"https://example.test/connect?key=synthetic-secret\"}"
        `shouldBe` Left (BodyRejected (ProviderError "local Ollama returned an error"))

    it "handles optional and require-empty success bodies" $ do
      source <- either fail pure (require "source model" (mkModel "fixture"))
      target <- either fail pure (require "target model" (mkModel "fixture-copy"))
      interpretSingle (prepareCopy (CopyRequest source target)) 200 "" `shouldBe` Right Nothing
      interpretSingle prepareTagsHead 200 "" `shouldBe` Right ()
      interpretSingle prepareTagsHead 200 " " `shouldBe` Left (BodyRejected UnexpectedBody)

  describe "the Chat streaming walkthrough" $ do
    prop "keeps the same deltas and terminal metrics under bounded chunk repartitioning" $
      QC.forAll (partition wire) $ \chunks ->
        QC.counterexample ("Chunk sizes: " ++ show (map BS.length chunks)) $
          chatOutcome chunks QC.=== Right (Right (["Hel", "lo!"], Just 2))

    it "accepts a terminal record at EOF without a final newline" $
      chatOutcome [chatProgressFixture <> "\n" <> chatTerminalFixture]
        `shouldBe` Right (Right (["Hel", "lo!"], Just 2))

    it "fails after progress when the response ends without a terminal record" $
      chatOutcome [chatProgressFixture <> "\n"] `shouldBe` Right (Left PrematureEOF)

    it "rejects an oversized record before interpreting it as JSON" $
      chatOutcome [BS.replicate 129 120] `shouldBe` Right (Left (FramingFailed (RecordTooLarge 128)))

    it "stops at terminal without reading a later chunk" $
      chatOutcome [wire, error "read beyond terminal"] `shouldBe` Right (Right (["Hel", "lo!"], Just 2))
  where
    wire = chatProgressFixture <> "\n \t\r\n" <> chatTerminalFixture <> "\n" <> BS.replicate 129 120
    chatOutcome chunks = do
      request <- require "model name" chatStreamRequest
      limit <- require "positive frame limit" (positiveByteCount 128)
      decode <- checked "HTTP status" (streamResponse request 200)
      pure $ do
        (parts, final) <- collectStream (readStream limit decode chunks)
        pure (map chatContent parts ++ [chatContent (finalMessage final)], evalCount (chatMetrics final))

-- Consume a nonempty prefix on every recursive step. Empty reads are separate.
partition :: ByteString -> QC.Gen [ByteString]
partition raw
  | BS.null raw = pure []
  | otherwise = do
      width <- QC.chooseInt (1, min 32 (BS.length raw))
      emptyRead <- QC.arbitrary
      let (chunk, rest) = BS.splitAt width raw
      tailChunks <- partition rest
      pure (if emptyRead then "" : chunk : tailChunks else chunk : tailChunks)
