{-# LANGUAGE OverloadedStrings #-}

module FramingSpec (spec) where

import Control.Monad (forM_)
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

    it "drains the Quint exact-limit witness one frame at a time" $ do
      policy <- just (positiveByteCount 1)
      let fresh = startFraming policy
      exact <- needInput (frameNext fresh "x")
      frameNext exact "" `shouldBe` Right (NeedInput exact)
      frameNext exact "\n\n\r" `shouldBe` Right (Frame "x" "\n\r")
      frameNext fresh "\n\r" `shouldBe` Right (Frame "" "\r")
      final <- needInput (frameNext fresh "\r")
      finishFraming final `shouldBe` Just "\r"
      frameNext exact "\r\n" `shouldBe` Left (RecordTooLarge 1)

    it "matches an LF split for every bounded input, limit and chunk partition" $ do
      let inputs = [word | size <- [0 .. 4], word <- sequence (replicate size "x\r\n")]
          cases = [(word, pieces) | word <- inputs, pieces <- partitions word]
      length cases `shouldBe` 3422
      forM_ [1 .. 3] $ \cap -> do
        policy <- just (positiveByteCount cap)
        forM_ cases $ \(word, pieces) ->
          (cap, pieces, replay policy (map Char8.pack pieces))
            `shouldBe` (cap, pieces, splitAtLF cap word)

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

-- Take each possible nonempty first chunk, then optionally insert one empty read.
partitions :: String -> [[String]]
partitions word = do
  chunks <- cuts word
  chunks : [take i chunks ++ "" : drop i chunks | i <- [0 .. length chunks]]
  where
    cuts [] = [[]]
    cuts bytes = [take n bytes : rest | n <- [1 .. length bytes], rest <- cuts (drop n bytes)]

type Outcome = ([BS.ByteString], Either FrameError (Maybe BS.ByteString))

-- The alphabet is ASCII, so every character represents one byte.
splitAtLF :: Int -> String -> Outcome
splitAtLF cap = go []
  where
    go seen bytes = case break (== '\n') bytes of
      (record, _) | length record > cap -> (seen, Left (RecordTooLarge cap))
      ("", "") -> (seen, Right Nothing)
      (record, "") -> (seen, Right (Just (Char8.pack record)))
      (record, _ : rest) -> go (seen ++ [Char8.pack record]) rest

replay :: PositiveByteCount -> [BS.ByteString] -> Outcome
replay policy = go [] fresh
  where
    fresh = startFraming policy
    go seen framer [] = (seen, Right (finishFraming framer))
    go seen framer (chunk : chunks) = case frameNext framer chunk of
      Left problem -> (seen, Left problem)
      Right (NeedInput partial) -> go seen partial chunks
      Right (Frame record suffix) ->
        go (seen ++ [record]) fresh (if BS.null suffix then chunks else suffix : chunks)
