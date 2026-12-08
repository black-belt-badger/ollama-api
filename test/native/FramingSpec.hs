{-# LANGUAGE OverloadedStrings #-}

module FramingSpec (spec) where

import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as Char8
import NativeTestSupport (fixtureModel, just, right)
import Ollama.Native.Contracts
import Ollama.Native.Framing
import Ollama.Native.Operations
import StreamChecks
import Test.Hspec

spec :: Spec
spec = do
  describe "bounded framing and offline interpretation" $ do
    it "handles exact limits, CRLF, empty records and split tails" $ do
      positiveByteCount 0 `shouldBe` Nothing
      positiveByteCount (-1) `shouldBe` Nothing
      policy <- just (positiveByteCount 4)
      let start = startFraming policy
      finishFraming start `shouldBe` Nothing
      frameNext start "\nrest" `shouldBe` Right (Frame "" "rest")
      partial <- needInput (frameNext start "ab")
      frameNext partial "" `shouldBe` Right (NeedInput partial)
      frameNext partial "c\r\ninvalid trailing data" `shouldBe` Right (Frame "abc\r" "invalid trailing data")
      exact <- needInput (frameNext partial "cd")
      finishFraming exact `shouldBe` Just "abcd"
      frameNext exact "\n" `shouldBe` Right (Frame "abcd" "")
      frameNext exact "e\n" `shouldBe` Left (RecordTooLarge 4)
      frameNext start "abcde\n" `shouldBe` Left (RecordTooLarge 4)

    it "applies protocol completion, EOF and caller stop before buffering trailing records" $ do
      model <- fixtureModel
      policy <- just (positiveByteCount 96)
      let progress = "{\"response\":\"Hel\",\"done\":false}\n"
          terminal = "{\"response\":\"lo!\",\"done\":true,\"total_duration\":17}"
          completed = (["Hel"], Right (Completed "lo!" (Just 17)))
          input = generateInput model "Say hello" "" defaultGenerateOptions
      decode <- right (streamResponse (prepareGenerateStream ConfiguredServer input) 200)
      let drive = interpretStream policy decode generateContent
            (\final -> Completed (generateContent (finalOutput final)) (totalDuration (generateMetrics final)))
      drive False [progress <> terminal <> "\n" <> Char8.replicate 200 'x', error "read after terminal"]
        `shouldBe` completed
      drive False [" \r\n" <> progress <> "{\"response\":\"l", "o!\",\"done\":true,\"total_duration\":17}"]
        `shouldBe` completed
      drive True [progress <> Char8.replicate 200 'x', error "read after stop"]
        `shouldBe` (["Hel"], Right CallerStopped)
      drive False [progress <> "{\"error\":\"model stopped\"}\n", error "read after error"]
        `shouldBe` (["Hel"], Left (ProtocolFailure (ProviderError "model stopped")))
      drive False [progress] `shouldBe` (["Hel"], Left PrematureEOF)
      drive False [BS.init progress] `shouldBe` (["Hel"], Left PrematureEOF)
      drive False [progress <> " \t"] `shouldBe` (["Hel"], Left PrematureEOF)
      drive False [progress <> "{"] `shouldSatisfy` \result -> case result of
        (["Hel"], Left (ProtocolFailure (MalformedResponse _))) -> True
        _ -> False
      drive False [progress <> Char8.replicate 97 'x'] `shouldBe` (["Hel"], Left (FramingFailure (RecordTooLarge 96)))

needInput :: Either FrameError FrameStep -> IO Framer
needInput (Right (NeedInput framer)) = pure framer
needInput result = fail ("expected a partial frame, got " <> show result)
