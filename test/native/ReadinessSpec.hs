{-# LANGUAGE OverloadedStrings #-}

module ReadinessSpec (spec) where

import Control.Monad (forM_)
import qualified Data.ByteString.Char8 as Char8
import NativeTestSupport (checkBodyless, checkGet, checkOnly200, malformed, right)
import Ollama.Native.Contracts
import Ollama.Native.Operations
import Ollama.Reply (fixedMember)
import Test.Hspec

spec :: Spec
spec = do
  describe "prepared server readiness" $ do
    forM_ [("/", prepareRootHead, "Ollama is running"),
           ("/api/version", prepareVersionHead, "{\"version\":\"0.40.19\"}"),
           ("/api/tags", prepareTagsHead, "{\"models\":[]}")]
      $ \(path, operation, getBody) -> it ("requires zero delivered bytes for HEAD " <> Char8.unpack path) $ do
        checkBodyless (singleRequest operation) "HEAD" ConfiguredServer ConfiguredByExecutor path ""
        checkOnly200 operation
        body <- right (singleResponse operation 200)
        case body of
          RequireEmpty () -> pure ()
          _ -> expectationFailure "expected RequireEmpty"
        interpretBody body "" `shouldBe` Right ()
        forM_ [getBody, "{\"error\":\"unavailable\"}", " \r\n"] $ \raw ->
          interpretBody body raw `shouldBe` Left UnexpectedBody

    it "requires the exact upstream plain text for GET /" $ do
      checkGet (singleRequest prepareRoot) ConfiguredServer ConfiguredByExecutor "/" ""
      checkOnly200 prepareRoot
      body <- right (singleResponse prepareRoot 200)
      interpretBody body "Ollama is running" `shouldBe` Right (ServerReadiness "Ollama is running")
      interpretBody body "" `shouldBe` Left MissingBody
      forM_ ["Ollama is running\n", "\"Ollama is running\"", "{\"error\":\"unavailable\"}", " ", "\xff"] $ \raw ->
        interpretBody body raw `shouldSatisfy` malformed

    it "requires typed cloud status and retains the original response bytes" $ do
      checkGet (singleRequest prepareStatus) ConfiguredServer ConfiguredByExecutor "/api/status" ""
      checkOnly200 prepareStatus
      body <- right (singleResponse prepareStatus 200)
      let raw = " { \"cloud\":{\"disabled\":true,\"source\":\"env\",\"extra\":1},\"extra\":true } "
      reply <- right (interpretBody body raw)
      replyBytes reply `shouldBe` raw
      let cloud = serverCloudStatus (replyValue reply)
      (cloudDisabled cloud, cloudSource cloud) `shouldBe` (True, "env")
      (fixedMember (replyFields reply) "cloud" >>= (\fields -> fixedMember fields "source"))
        `shouldSatisfy` (/= Nothing)
      fmap replyValue (interpretBody body "{\"cloud\":{\"disabled\":false,\"source\":\"\"}}")
        `shouldBe` Right (ServerStatus (CloudStatus False ""))
      interpretBody body "" `shouldBe` Left MissingBody
      interpretBody body "{\"error\":\"unavailable\",\"cloud\":null}"
        `shouldBe` Left (ProviderError "unavailable")
      forM_ [" ", "{", "[]", "{}", "{\"cloud\":null}", "{\"cloud\":[]}",
             "{\"cloud\":{\"source\":\"env\"}}", "{\"cloud\":{\"disabled\":true}}",
             "{\"cloud\":{\"disabled\":\"true\",\"source\":\"env\"}}",
             "{\"cloud\":{\"disabled\":false,\"source\":null}}",
             "{\"cloud\":{\"disabled\":true,\"disabled\":false,\"source\":\"env\"}}",
             "{\"error\":false,\"cloud\":{\"disabled\":false,\"source\":\"fixture\"}}"] $ \invalid ->
        interpretBody body invalid `shouldSatisfy` malformed
