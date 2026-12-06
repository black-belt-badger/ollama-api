{-# LANGUAGE OverloadedStrings #-}

module ExampleSpec (exampleSpec) where

import Control.Monad (forM_)
import Data.ByteString (ByteString)
import qualified Data.ByteString as BS
import EndpointRecipes (endpointRecipes)
import ModuleExamples (moduleRecipes)
import Ollama.Native.Contracts (chatContent, chatMetrics, evalCount, finalMessage)
import Ollama.Native.Framing (FrameError (RecordTooLarge), positiveByteCount)
import Ollama.Native.Operations (streamResponse)
import Recipe (checked, require)
import StreamExample
import Test.Hspec
import Test.Hspec.QuickCheck (prop)
import qualified Test.QuickCheck as QC

exampleSpec :: Spec
exampleSpec = describe "shipped offline examples" $ do
  forM_ (endpointRecipes ++ moduleRecipes) $ \(name, recipe) ->
    it name $ either expectationFailure (const (pure ())) recipe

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
