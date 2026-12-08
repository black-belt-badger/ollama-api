{-# LANGUAGE OverloadedStrings #-}

module SystemOneSpec (spec) where

import Control.Monad (forM_)
import Data.Aeson (Value (Null, String), (.=))
import qualified Data.Aeson as Aeson (object)
import qualified Data.ByteString.Char8 as Char8
import qualified Data.ByteString.Lazy as LBS
import Data.Either (isLeft, isRight)
import qualified Data.Text.Encoding as Text (decodeUtf8)
import NativeTestSupport (checkJSON, fixtureModel, just, malformed, right)
import Ollama.Native.Contracts
import Ollama.Native.Operations
import qualified Ollama.SystemOne as SystemOne
import Test.Hspec

spec :: Spec
spec = do
  describe "native System One field conformance" $ do
    it "preserves structured System One state and instructions and binds them to the submitted questions" $ do
      model <- fixtureModel
      runner <- just (nonEmptyText "mlx")
      state <- just (mkState "text")
      let rawState = "{ \"z\":-0.00e+2, \"a\":[\"latest\"] }"
          rawQuestions = "{ \"z\":{\"type\":\"noul\",\"instructions\":[\"object\",{\"a\":1}]},"
            <> "\"a\":{\"type\":\"noul\",\"instructions\":\"text\"} }"
          oldQuestions = "{\"\\u007a\":{\"type\":\"noul\",\"instructions\":\"text\"},"
            <> "\"a\":{\"type\":\"noul\",\"instructions\":\"text\"}}"
          raw = " { \"model\":\"fixture\",\"answers\":{\"z\":{\"type\":\"noul\",\"noul\":0.25},"
            <> "\"a\":{\"type\":\"noul\",\"noul\":0.75}},\"usage\":{\"input_tokens\":5,\"output_tokens\":2},"
            <> "\"prompt_eval_cached_count\":0 } "
      questions <- right (parseQuestions oldQuestions)
      let oldRequest = mkSystemOneRequest model state questions [] Nothing
          legacy = prepareSystemOne ConfiguredServer oldRequest
          adapted = prepareNativeSystemOne Nothing (nativeSystemOneFromRequest oldRequest)
          reversed = "{\"model\":\"fixture\",\"answers\":{\"a\":{\"type\":\"noul\",\"noul\":0.75},"
            <> "\"z\":{\"type\":\"noul\",\"noul\":0.25}},\"usage\":{\"input_tokens\":5,\"output_tokens\":2}}"
          expected = [("z", NativeNoulAnswer 0.25), ("a", NativeNoulAnswer 0.75)]
      singleRequest adapted `shouldBe` singleRequest legacy
      legacyBody <- right (singleResponse legacy 200)
      adaptedBody <- right (singleResponse adapted 200)
      (systemOneAnswers <$> interpretBody legacyBody raw) `shouldBe`
        Right [("a", NoulAnswer 0.75), ("z", NoulAnswer 0.25)]
      adaptedReply <- right (interpretBody adaptedBody reversed)
      nativeDecisionAnswers (replyValue adaptedReply) `shouldBe` expected
      replyBytes adaptedReply `shouldBe` reversed
      structured <- right (nativeSystemOneRequest model rawState rawQuestions [] Nothing)
      let operation = prepareNativeSystemOne (Just runner) structured
      checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/v1/systemone" $ JSONBytes
        ("{\"runner\":\"mlx\",\"model\":\"fixture\",\"state\":" <> LBS.fromStrict rawState
          <> ",\"questions\":" <> LBS.fromStrict rawQuestions <> "}")
      body <- right (singleResponse operation 200)
      reply <- right (interpretBody body raw)
      replyBytes reply `shouldBe` raw
      nativeDecisionCachedTokens (replyValue reply) `shouldBe` Just 0
      nativeDecisionAnswers (replyValue reply) `shouldBe` expected
      let missingAnswer = "{\"model\":\"fixture\",\"answers\":{\"z\":{\"type\":\"noul\",\"noul\":0.25}},"
            <> "\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
          counts count = "{\"model\":\"fixture\",\"answers\":{\"z\":{\"type\":\"noul\",\"noul\":0.25},"
            <> "\"a\":{\"type\":\"noul\",\"noul\":0.75}},\"usage\":{\"input_tokens\":5,\"output_tokens\":2}"
            <> count <> "}"
      interpretBody body missingAnswer `shouldSatisfy` malformed
      fmap (nativeDecisionCachedTokens . replyValue) (interpretBody body (counts "")) `shouldBe` Right Nothing
      fmap (nativeDecisionCachedTokens . replyValue)
        (interpretBody body (counts ",\"prompt_eval_cached_count\":9223372036854775807"))
        `shouldBe` Right (Just maxBound)
      forM_ ["-1", "9223372036854775808", "1.5", "1e70000", "\"4\""] $ \invalid ->
        interpretBody body (counts (",\"prompt_eval_cached_count\":" <> invalid)) `shouldSatisfy` malformed
      forM_ ["", "{\"a\":1,\"a\":2}", "[1] trailing"] $ \invalid ->
        (const () <$> nativeSystemOneRequest model invalid rawQuestions [] Nothing) `shouldSatisfy` isLeft
      (const () <$> nativeSystemOneRequest model rawState
        "{\"z\":{\"type\":\"noul\",\"instructions\":{\"step\":1,\"step\":2}}}" [] Nothing) `shouldSatisfy` isLeft

    it "binds an adapted System One reply without scanning the request images" $ do
      model <- fixtureModel
      state <- just (mkState "text")
      questions <- right (parseQuestions
        "{\"q\":{\"type\":\"choice\",\"instructions\":\"Pick\",\"criteria\":{\"\\u007a\":null,\"a\":null}}}")
      -- The encoded image array exceeds the checked JSON value limit.
      let images = replicate 262144 (SystemOne.encodeMedia "x")
          request = mkSystemOneRequest model state questions images Nothing
          legacy = prepareSystemOne ConfiguredServer request
          adapted = prepareNativeSystemOne Nothing (nativeSystemOneFromRequest request)
          raw = "{\"model\":\"fixture\",\"answers\":{\"q\":{\"type\":\"choice\",\"choice\":\"z\","
            <> "\"probabilities\":{\"a\":0.5,\"z\":0.5},\"confidence\":1}},"
            <> "\"usage\":{\"input_tokens\":1,\"output_tokens\":1}}"
      singleRequest adapted `shouldBe` singleRequest legacy
      body <- right (singleResponse adapted 200)
      reply <- right (interpretBody body raw)
      nativeDecisionAnswers (replyValue reply) `shouldBe`
        [("q", NativeChoiceAnswer "z" [("z", 0.5), ("a", 0.5)] 1)]
      replyBytes reply `shouldBe` raw

    it "preserves omitted instructions for the D3 and AutoTrust score scales" $ do
      model <- fixtureModel
      -- D3 accepts two levels and AutoTrust requires six.
      let rawState = "\"x\""
          fixtures =
            [ ( "[\"low\",\"high\"]", "{\"0\":\"low\",\"1\":\"high\"}", "{\"0\":0,\"1\":1}", "1"
              , NativeScoreAnswer 1 (map String ["low", "high"]) [0, 1] 1 )
            , ( "[\"zero\",\"one\",\"two\",\"three\",\"four\",\"five\"]"
              , "{\"0\":\"zero\",\"1\":\"one\",\"2\":\"two\",\"3\":\"three\",\"4\":\"four\",\"5\":\"five\"}"
              , "{\"0\":0,\"1\":0,\"2\":0,\"3\":0,\"4\":0,\"5\":1}", "5"
              , NativeScoreAnswer 5 (map String ["zero", "one", "two", "three", "four", "five"]) [0, 0, 0, 0, 0, 1] 1 )
            ]
      forM_ fixtures $ \(criteria, legend, probabilities, score, answer) -> do
        let questions = "{ \"rating\":{\"type\":\"score\",\"criteria\":" <> criteria <> "} }"
            response = "{\"model\":\"fixture\",\"answers\":{\"rating\":{\"type\":\"score\",\"score\":" <> score
              <> ",\"legend\":" <> legend <> ",\"probabilities\":" <> probabilities <> ",\"confidence\":1}},"
              <> "\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
        (const () <$> parseQuestions questions) `shouldSatisfy` isLeft
        request <- right (nativeSystemOneRequest model rawState questions [] Nothing)
        let operation = prepareNativeSystemOne Nothing request
        checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/v1/systemone"
          (JSONBytes ("{\"model\":\"fixture\",\"state\":\"x\",\"questions\":" <> LBS.fromStrict questions <> "}"))
        body <- right (singleResponse operation 200)
        reply <- right (interpretBody body response)
        replyValue reply `shouldBe` NativeSystemOneReply model [("rating", answer)] (SystemOne.Usage 5 1) Nothing
        replyBytes reply `shouldBe` response

    it "preserves JSON score criteria and exposes Clef and Kev legends in scale order" $ do
      model <- fixtureModel
      let rawQuestions criteria = "{ \"rating\":{\"type\":\"score\",\"instructions\":\"Rate\",\"criteria\":" <> criteria <> "} }"
          response score legend probabilities confidence =
            "{\"model\":\"fixture\",\"answers\":{\"rating\":{\"type\":\"score\",\"score\":" <> score
            <> ",\"legend\":" <> legend <> ",\"probabilities\":" <> probabilities <> ",\"confidence\":" <> confidence
            <> "}},\"usage\":{\"input_tokens\":123,\"output_tokens\":0}}"
          fixtures =
            [ ( "[ null, { \"text\" : \"H\\u0069gh\" } ]"
              , response "0.875" "{\"1\":{\"text\":\"High\"},\"0\":null}" "{\"1\":0.875,\"0\":0.125}" "0.5"
              , NativeScoreAnswer 0.875 [Null, Aeson.object ["text" .= String "High"]] [0.125, 0.875] 0.5 )
            , ( "[\"low\", null, { \"high\" : true }]"
              , response "1" "{\"2\":\"high: True\",\"0\":\"low\",\"1\":\"\"}"
                  "{\"2\":0.2119,\"0\":0.2119,\"1\":0.5761}" "0.3642"
              , NativeScoreAnswer 1 (map String ["low", "", "high: True"]) [0.2119, 0.5761, 0.2119] 0.3642 )
            ]
      forM_ fixtures $ \(criteria, wire, answer) -> do
        let questions = rawQuestions criteria
        (const () <$> parseQuestions questions) `shouldSatisfy` isLeft
        request <- right (nativeSystemOneRequest model "null" questions [] Nothing)
        let operation = prepareNativeSystemOne Nothing request
        checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/v1/systemone"
          (JSONBytes ("{\"model\":\"fixture\",\"state\":null,\"questions\":" <> LBS.fromStrict questions <> "}"))
        body <- right (singleResponse operation 200)
        reply <- right (interpretBody body wire)
        replyValue reply `shouldBe` NativeSystemOneReply model [("rating", answer)] (SystemOne.Usage 123 0) Nothing
        replyBytes reply `shouldBe` wire
      request <- right (nativeSystemOneRequest model "null" (rawQuestions "[null,{\"high\":true}]") [] Nothing)
      body <- right (singleResponse (prepareNativeSystemOne Nothing request) 200)
      let legend = "{\"0\":null,\"1\":{\"high\":true}}"
          probabilities = "{\"0\":0,\"1\":1}"
      forM_
        [ response "1" "{\"0\":null}" probabilities "1"
        , response "1" "{\"0\":null,\"2\":{\"high\":true}}" probabilities "1"
        , response "1" "{\"0\":null,\"0\":null,\"1\":{\"high\":true}}" probabilities "1"
        , response "1" legend "{\"0\":0,\"2\":1}" "1"
        , response "1.01" legend probabilities "1"
        , "{\"model\":\"fixture\",\"answers\":{\"rating\":{\"type\":\"noul\",\"noul\":0.75}},"
            <> "\"usage\":{\"input_tokens\":123,\"output_tokens\":0}}"
        ] $ \invalid -> interpretBody body invalid `shouldSatisfy` malformed
      forM_ ["null", "{}", "[]", "[{\"nested\":true,\"nested\":false}]"] $ \invalid ->
        (const () <$> nativeSystemOneRequest model "null" (rawQuestions invalid) [] Nothing) `shouldSatisfy` isLeft

    it "preserves Kev scalar state and instructions as submitted JSON" $ do
      model <- fixtureModel
      let response = "{\"model\":\"fixture\",\"answers\":{\"urgent\":{\"type\":\"noul\",\"noul\":0.8808}},"
            <> "\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
          expected = NativeSystemOneReply model [("urgent", NativeNoulAnswer 0.8808)] (SystemOne.Usage 5 1) Nothing
      forM_ [("true", "\"Urgent?\""), ("false", "true"), (" -0.00e+2 ", "1"), ("null", "null")] $ \(state, instructions) -> do
        let questions = "{\"urgent\":{\"type\":\"noul\",\"instructions\":" <> instructions <> "}}"
        (const () <$> parseStateJSON state) `shouldSatisfy` isLeft
        request <- right (nativeSystemOneRequest model state questions [] Nothing)
        let operation = prepareNativeSystemOne Nothing request
        checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/v1/systemone" (JSONBytes
          ("{\"model\":\"fixture\",\"state\":" <> LBS.fromStrict state <> ",\"questions\":" <> LBS.fromStrict questions <> "}"))
        body <- right (singleResponse operation 200)
        reply <- right (interpretBody body response)
        replyValue reply `shouldBe` expected
        replyBytes reply `shouldBe` response

    it "preserves JSON-valued System One choice descriptions and binds the reply to the submitted keys" $ do
      model <- fixtureModel
      let rawQuestions = "{ \"selection\": {\"type\":\"choice\",\"instructions\":\"Pick\","
            <> "\"criteria\": {\"late\":{\"weight\": 1.00e+0}, \"early\":[\"now\",true]} } }"
          response answer = "{\"model\":\"fixture\",\"answers\":{\"selection\":" <> answer
            <> "},\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
          choice probabilities = "{\"type\":\"choice\",\"choice\":\"late\",\"probabilities\":" <> probabilities
            <> ",\"confidence\":0.5}"
          replyWire = response (choice "{\"late\":0.75,\"early\":0.25}")
          expected = NativeSystemOneReply model
            [("selection", NativeChoiceAnswer "late" [("late", 0.75), ("early", 0.25)] 0.5)] (SystemOne.Usage 5 1) Nothing
      (const () <$> parseQuestions rawQuestions) `shouldSatisfy` isLeft
      request <- right (nativeSystemOneRequest model "\"state\"" rawQuestions [] Nothing)
      let operation = prepareNativeSystemOne Nothing request
      checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/v1/systemone"
        (JSONBytes ("{\"model\":\"fixture\",\"state\":\"state\",\"questions\":" <> LBS.fromStrict rawQuestions <> "}"))
      body <- right (singleResponse operation 200)
      reply <- right (interpretBody body replyWire)
      replyValue reply `shouldBe` expected
      replyBytes reply `shouldBe` replyWire
      forM_ [choice "{\"late\":0.75,\"other\":0.25}", "{\"type\":\"noul\",\"noul\":0.75}"] $ \answer ->
        interpretBody body (response answer) `shouldSatisfy` malformed
      forM_ ["[]", "null", "{}", "{\" \":null}", "{\"\\u0085\":null}"] $ \criteria ->
        (const () <$> nativeSystemOneRequest model "\"state\""
          ("{\"selection\":{\"type\":\"choice\",\"criteria\":" <> criteria <> "}}") [] Nothing)
          `shouldSatisfy` isLeft

    it "projects tied choice probabilities in submitted order through both native request builders" $ do
      model <- fixtureModel
      state <- just (mkState "text")
      let rawQuestions = "{\"selection\":{\"criteria\":{\"\\u007a\":\"Last\", \"a\":\"First\"},"
            <> "\"type\":\"choice\",\"instructions\":\"Pick\"}}"
          response probabilities = "{\"model\":\"fixture\",\"answers\":{\"selection\":{\"type\":\"choice\","
            <> "\"choice\":\"z\",\"confidence\":0,\"probabilities\":" <> probabilities
            <> "}},\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
          tied = response "{\"a\":0.5,\"z\":0.5}"
      questions <- right (parseQuestions rawQuestions)
      native <- right (nativeSystemOneRequest model "\"text\"" rawQuestions [] Nothing)
      forM_ [native, nativeSystemOneFromRequest (mkSystemOneRequest model state questions [] Nothing)] $ \request -> do
        let operation = prepareNativeSystemOne Nothing request
        checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/v1/systemone"
          (JSONBytes ("{\"model\":\"fixture\",\"state\":\"text\",\"questions\":" <> LBS.fromStrict rawQuestions <> "}"))
        body <- right (singleResponse operation 200)
        reply <- right (interpretBody body tied)
        nativeDecisionAnswers (replyValue reply)
          `shouldBe` [("selection", NativeChoiceAnswer "z" [("z", 0.5), ("a", 0.5)] 0)]
        replyBytes reply `shouldBe` tied
        forM_ ["{\"z\":0.3,\"a\":0.7}", "{\"z\":0.6,\"a\":0.6}", "{\"z\":0.5,\"b\":0.5}"] $ \invalid ->
          interpretBody body (response invalid) `shouldSatisfy` malformed

    it "preserves JSON-valued System One noul descriptions and decodes the typed answer" $ do
      model <- fixtureModel
      let rawQuestions criteria = "{ \"approved\": {\"type\":\"noul\",\"instructions\":\"Approved?\","
            <> "\"criteria\":" <> criteria <> "} }"
          structured = " {\"true\": {\"test\":\"ready\"}, \"false\":[null,0]} "
          response answer = "{\"model\":\"fixture\",\"answers\":{\"approved\":" <> answer
            <> "},\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
          replyWire = response "{\"type\":\"noul\",\"noul\":0.625}"
          expected = NativeSystemOneReply model [("approved", NativeNoulAnswer 0.625)] (SystemOne.Usage 5 1) Nothing
      (const () <$> parseQuestions (rawQuestions structured)) `shouldSatisfy` isLeft
      forM_ [structured, "null", "{}"] $ \criteria -> do
        let questions = rawQuestions criteria
        request <- right (nativeSystemOneRequest model "\"state\"" questions [] Nothing)
        let operation = prepareNativeSystemOne Nothing request
        checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/v1/systemone"
          (JSONBytes ("{\"model\":\"fixture\",\"state\":\"state\",\"questions\":" <> LBS.fromStrict questions <> "}"))
        body <- right (singleResponse operation 200)
        reply <- right (interpretBody body replyWire)
        replyValue reply `shouldBe` expected
        replyBytes reply `shouldBe` replyWire
        interpretBody body (response "{\"type\":\"choice\",\"choice\":\"true\",\"probabilities\":{\"true\":1},\"confidence\":1}")
          `shouldSatisfy` malformed
      forM_ ["[]", "false", "{\"true\":null,\"other\":{}}"] $ \criteria ->
        (const () <$> nativeSystemOneRequest model "\"state\"" (rawQuestions criteria) [] Nothing)
          `shouldSatisfy` isLeft

    it "accepts Kev rounding for six System One choices and still validates the distribution" $ do
      model <- fixtureModel
      state <- just (mkState "text")
      let keys = ["a", "b", "c", "d", "e", "f"]
          member key value = "\"" <> key <> "\":" <> value
          object members = "{" <> Char8.intercalate "," members <> "}"
          rawQuestions = "{\"question\":{\"type\":\"choice\",\"instructions\":\"Pick\",\"criteria\":"
            <> object [member key "null" | key <- keys] <> "}}"
          response probabilities = "{\"model\":\"fixture\",\"answers\":{\"question\":{\"type\":\"choice\",\"choice\":\"a\","
            <> "\"probabilities\":" <> object [member key value | (key, value) <- probabilities]
            <> ",\"confidence\":0}},\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
          equal = [(key, "0.1667") | key <- keys]
          expected = [("question", NativeChoiceAnswer "a" [(Text.decodeUtf8 key, 0.1667) | key <- keys] 0)]
      questions <- right (parseQuestions rawQuestions)
      let legacyRequest = mkSystemOneRequest model state questions [] Nothing
      legacy <- right (singleResponse (prepareSystemOne ConfiguredServer legacyRequest) 200)
      interpretBody legacy (response equal) `shouldBe` Left (MalformedResponse "Error in $: probabilities must sum to one")
      native <- right (nativeSystemOneRequest model "\"text\"" rawQuestions [] Nothing)
      forM_ [native, nativeSystemOneFromRequest legacyRequest] $ \request -> do
        body <- right (singleResponse (prepareNativeSystemOne Nothing request) 200)
        reply <- right (interpretBody body (response equal))
        nativeDecisionAnswers (replyValue reply) `shouldBe` expected
        replyBytes reply `shouldBe` response equal
        forM_
          [ ("a", "0.1668") : drop 1 equal
          , ("a", "0.1667") : [(key, "0.1666") | key <- drop 1 keys]
          ] $ \boundary -> interpretBody body (response boundary) `shouldSatisfy` isRight
        forM_
          [ drop 1 equal
          , ("g", "0.1667") : drop 1 equal
          , ("a", "1.0001") : [(key, "0") | key <- drop 1 keys]
          , ("a", "1") : ("b", "-0.0001") : [(key, "0") | key <- drop 2 keys]
          , ("a", "0.1666") : ("b", "0.1668") : drop 2 equal
          , ("a", "0.1669") : drop 1 equal
          , [(key, "0.1666") | key <- keys]
          ] $ \invalid -> interpretBody body (response invalid) `shouldSatisfy` malformed

    it "keeps the fixed System One tolerance for off-grid probabilities" $ do
      model <- fixtureModel
      let keys = [Char8.pack (show index) | index <- [0 .. 254 :: Int]]
          object value = "{" <> Char8.intercalate "," ["\"" <> key <> "\":" <> value | key <- keys] <> "}"
          rawQuestions = "{\"question\":{\"type\":\"choice\",\"instructions\":\"Pick\",\"criteria\":"
            <> object "null" <> "}}"
          response value = "{\"model\":\"fixture\",\"answers\":{\"question\":{\"type\":\"choice\",\"choice\":\"0\","
            <> "\"probabilities\":" <> object value
            <> ",\"confidence\":0}},\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
      request <- right (nativeSystemOneRequest model "\"state\"" rawQuestions [] Nothing)
      body <- right (singleResponse (prepareNativeSystemOne Nothing request) 200)
      interpretBody body (response "0.00392157") `shouldSatisfy` isRight
      interpretBody body (response "3.900e-3") `shouldSatisfy` isRight
      (() <$ interpretBody body (response "0.00397")) `shouldSatisfy` malformed

    it "accepts Kev rounding in a System One score and checks its ordered legend" $ do
      model <- fixtureModel
      let rawQuestions = "{\"rating\":{\"type\":\"score\",\"instructions\":\"Rate\","
            <> "\"criteria\":[\"zero\",\"one\",\"two\",\"three\",\"four\",\"five\"]}}"
          response first = "{\"model\":\"fixture\",\"answers\":{\"rating\":{\"type\":\"score\",\"score\":2.5,"
            <> "\"legend\":{\"0\":\"" <> first <> "\",\"1\":\"one\",\"2\":\"two\",\"3\":\"three\",\"4\":\"four\",\"5\":\"five\"},"
            <> "\"probabilities\":{\"0\":0.1667,\"1\":0.1667,\"2\":0.1667,\"3\":0.1667,\"4\":0.1667,\"5\":0.1667},"
            <> "\"confidence\":0}},\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
          expected = [("rating", NativeScoreAnswer 2.5 (map String ["zero", "one", "two", "three", "four", "five"])
            (replicate 6 0.1667) 0)]
      request <- right (nativeSystemOneRequest model "\"state\"" rawQuestions [] Nothing)
      body <- right (singleResponse (prepareNativeSystemOne Nothing request) 200)
      reply <- right (interpretBody body (response "zero"))
      nativeDecisionAnswers (replyValue reply) `shouldBe` expected
      interpretBody body (response "five") `shouldSatisfy` malformed

    it "preserves raw score labels and accepts the ordered Strands legend" $ do
      model <- fixtureModel
      let rawQuestions = "{\"rating\":{\"type\":\"score\",\"instructions\":{\"rule\":\"Rate\"},"
            <> "\"criteria\":[\" low \",\"\\u0085high\\u2028\"]}}"
          response legend = "{\"model\":\"fixture\",\"answers\":{\"rating\":{\"type\":\"score\",\"score\":1,"
            <> "\"legend\":" <> legend <> ",\"probabilities\":{\"0\":0,\"1\":1},"
            <> "\"confidence\":1}},\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
      request <- right (nativeSystemOneRequest model "\"state\"" rawQuestions [] Nothing)
      let operation = prepareNativeSystemOne Nothing request
      checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/v1/systemone"
        (JSONBytes ("{\"model\":\"fixture\",\"state\":\"state\",\"questions\":" <> LBS.fromStrict rawQuestions <> "}"))
      body <- right (singleResponse operation 200)
      forM_ [("{\"0\":\"low\",\"1\":\"high\"}", ["low", "high"]),
             ("{\"0\":\" low \",\"1\":\"\\u0085high\\u2028\"}", [" low ", "\x85high\x2028"])] $ \(legend, labels) -> do
        reply <- right (interpretBody body (response legend))
        nativeDecisionAnswers (replyValue reply)
          `shouldBe` [("rating", NativeScoreAnswer 1 (map String labels) [0, 1] 1)]
        replyBytes reply `shouldBe` response legend
      forM_ ["{\"0\":\"high\",\"1\":\"low\"}", "{\"0\":\"other\",\"1\":\"high\"}", "{\"0\":null,\"1\":\"high\"}",
             "{\"0\":\"low\",\"1\":\"\\u0085high\\u2028\"}", "{\"0\":\"low\",\"2\":\"high\"}"] $ \invalid ->
        interpretBody body (response invalid) `shouldSatisfy` malformed

    it "preserves a System One score rounded above the upper endpoint by Strands" $ do
      model <- fixtureModel
      let rawQuestions = "{\"rating\":{\"type\":\"score\",\"instructions\":\"Rate\","
            <> "\"criteria\":[\"zero\",\"one\",\"two\",\"three\",\"four\",\"five\",\"six\"]}}"
          labels = ["zero", "one", "two", "three", "four", "five", "six"]
          -- The pinned scorer rounds this weighted sum above 6 for float32
          -- logits [-100, -100, -100, -100, -100, -36.8, 0].
          response score = "{\"model\":\"fixture\",\"answers\":{\"rating\":{\"type\":\"score\",\"score\":" <> score
            <> ",\"legend\":{\"0\":\"zero\",\"1\":\"one\",\"2\":\"two\",\"3\":\"three\",\"4\":\"four\",\"5\":\"five\",\"6\":\"six\"},"
            <> "\"probabilities\":{\"0\":3.720075976020836e-44,\"1\":3.720075976020836e-44,"
            <> "\"2\":3.720075976020836e-44,\"3\":3.720075976020836e-44,\"4\":3.720075976020836e-44,"
            <> "\"5\":1.0422295857173558e-16,\"6\":1},\"confidence\":0.9999999999999985}},"
            <> "\"usage\":{\"input_tokens\":10,\"output_tokens\":1}}"
          probabilities = replicate 5 3.720075976020836e-44 <> [1.0422295857173558e-16, 1]
      request <- right (nativeSystemOneRequest model "\"state\"" rawQuestions [] Nothing)
      body <- right (singleResponse (prepareNativeSystemOne Nothing request) 200)
      forM_ [("6", 6), ("6.000000000000001", 6.000000000000001)] $ \(wire, score) -> do
        reply <- right (interpretBody body (response wire))
        nativeDecisionAnswers (replyValue reply)
          `shouldBe` [("rating", NativeScoreAnswer score (map String labels) probabilities 0.9999999999999985)]
        replyBytes reply `shouldBe` response wire
      forM_ ["6.000000000001", "6.01", "-1e-16"] $ \invalid ->
        interpretBody body (response invalid) `shouldSatisfy` malformed

    it "binds a one-option choice and an eleven-level score without broadening the legacy builder" $ do
      model <- fixtureModel
      let indices = [Char8.pack (show index) | index <- [0 .. 10 :: Int]]
          label index = "\"level " <> index <> "\""
          object value = "{" <> Char8.intercalate "," ["\"" <> index <> "\":" <> value index | index <- indices] <> "}"
          choice = "{\"selection\":{\"type\":\"choice\",\"instructions\":\"Pick\",\"criteria\":{\"only\":null}}"
          score = "\"rating\":{\"type\":\"score\",\"instructions\":\"Rate\",\"criteria\":["
            <> Char8.intercalate "," (map label indices) <> "]}"
          rawQuestions = choice <> "," <> score <> "}"
          response value = "{\"model\":\"fixture\",\"answers\":{\"rating\":{\"type\":\"score\",\"score\":" <> value
            <> ",\"legend\":" <> object label <> ",\"probabilities\":"
            <> object (\index -> if index == "10" then "1" else "0") <> ",\"confidence\":1},"
            <> "\"selection\":{\"type\":\"choice\",\"choice\":\"only\",\"probabilities\":{\"only\":1},\"confidence\":1}},"
            <> "\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}"
      forM_ [choice <> "}", "{" <> score <> "}"] $ \legacyQuestions ->
        (const () <$> parseQuestions legacyQuestions) `shouldSatisfy` isLeft
      request <- right (nativeSystemOneRequest model "\"state\"" rawQuestions [] Nothing)
      let operation = prepareNativeSystemOne Nothing request
      checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/v1/systemone"
        (JSONBytes ("{\"model\":\"fixture\",\"state\":\"state\",\"questions\":" <> LBS.fromStrict rawQuestions <> "}"))
      body <- right (singleResponse operation 200)
      reply <- right (interpretBody body (response "1e1"))
      nativeDecisionAnswers (replyValue reply)
        `shouldBe` [ ("selection", NativeChoiceAnswer "only" [("only", 1)] 1)
                   , ("rating", NativeScoreAnswer 10 [String ("level " <> Text.decodeUtf8 index) | index <- indices]
                       (replicate 10 0 <> [1]) 1) ]
      interpretBody body (response "9.999") `shouldSatisfy` isRight
      forM_ ["10.0001", "11", "-0.1", "1e65535"] $ \invalid ->
        interpretBody body (response invalid) `shouldSatisfy` malformed

    it "rejects success fields in a System One error envelope" $ do
      model <- fixtureModel
      request <- right (nativeSystemOneRequest model "\"state\""
        "{\"question\":{\"type\":\"noul\",\"instructions\":\"text\"}}" [] Nothing)
      body <- right (singleResponse (prepareNativeSystemOne Nothing request) 200)
      interpretBody body "{\"error\":\"decision failed\"}" `shouldBe` Left (ProviderError "decision failed")
      forM_ ["\"prompt_eval_cached_count\":-1", "\"prompt_eval_cached_count\":0", "\"prompt_eval_cached_count\":null",
             "\"model\":\"fixture\"", "\"answers\":{}", "\"usage\":{}"] $ \successField ->
        interpretBody body ("{\"error\":\"decision failed\"," <> successField <> "}") `shouldSatisfy` malformed

  describe "prepared System One" $ do
    it "keeps System One integer keep-alive boundaries and residency values" $ do
      model <- fixtureModel
      state <- just (mkState "text")
      let questionBytes = "{\"q\":{\"type\":\"choice\",\"instructions\":\"Pick\",\"criteria\":{\"a\":null,\"b\":null}}}"
      questions <- right (parseQuestions questionBytes)
      forM_ [("9223372036854775807", "9223372036854775807"), ("0", "0"), ("-1", "-1")] $ \(input, seconds) -> do
        keepAlive <- right (parseKeepAlive input)
        let request = mkSystemOneRequest model state questions [] (Just keepAlive)
        checkJSON (singleRequest (prepareSystemOne ConfiguredServer request)) ConfiguredServer ConfiguredByExecutor
          "/v1/systemone" (JSONBytes
            ("{\"model\":\"fixture\",\"state\":\"text\",\"questions\":"
              <> LBS.fromStrict questionBytes <> ",\"keep_alive\":" <> seconds <> "}"))
      forM_ ["9223372036854775808", "-9223372036854775809", "-2"] $ \input ->
        (() <$ parseKeepAlive input) `shouldBe` Left "keep-alive seconds out of range"

    it "binds the System One decoder to the sent names, alternatives and score scale" $ do
      model <- fixtureModel
      state <- just (mkState "fixture state")
      let choice = "{\"type\":\"choice\",\"instructions\":\"Pick\",\"criteria\":{\"b\":null,\"a\":null}}"
          score = "{\"type\":\"score\",\"instructions\":\"Rate\",\"criteria\":[\"low\",\"high\"]}"
          questionBytes = "{\"selection\":" <> choice <> ",\"rating\":" <> score <> "}"
          request questions = mkSystemOneRequest model state questions [] Nothing
          raw = "{\"model\":\"fixture\",\"answers\":{\"selection\":{\"type\":\"choice\",\"choice\":\"a\","
            <> "\"probabilities\":{\"a\":0.75,\"b\":0.25},\"confidence\":0.5},\"rating\":{\"type\":\"score\","
            <> "\"score\":0.25,\"legend\":{\"0\":\"low\",\"1\":\"high\"},\"probabilities\":{\"0\":0.75,\"1\":0.25},"
            <> "\"confidence\":0.5}},\"usage\":{\"input_tokens\":10,\"output_tokens\":1}}"
      questions <- right (parseQuestions questionBytes)
      let local = prepareSystemOne ConfiguredServer (request questions)
          cloud = prepareSystemOne OllamaCloud (request questions)
          expected = JSONBytes ("{\"model\":\"fixture\",\"state\":\"fixture state\",\"questions\":"
            <> LBS.fromStrict questionBytes <> "}")
      checkJSON (singleRequest local) ConfiguredServer ConfiguredByExecutor "/v1/systemone" expected
      checkJSON (singleRequest cloud) OllamaCloud DirectCloudBearer "/v1/systemone" expected
      body <- right (singleResponse local 200)
      response <- right (interpretBody body raw)
      map fst (systemOneAnswers response) `shouldBe` ["rating", "selection"]
      forM_
        [ "{\"different\":" <> choice <> ",\"rating\":" <> score <> "}"
        , "{\"selection\":{\"type\":\"choice\",\"instructions\":\"Pick\",\"criteria\":{\"c\":null,\"a\":null}},\"rating\":" <> score <> "}"
        , "{\"selection\":" <> choice <> ",\"rating\":{\"type\":\"score\",\"instructions\":\"Rate\",\"criteria\":[\"low\",\"mid\",\"high\"]}}"
        ] $ \different -> do
          other <- right (parseQuestions different)
          otherBody <- right (singleResponse (prepareSystemOne OllamaCloud (request other)) 200)
          interpretBody otherBody raw `shouldSatisfy` malformed
      interpretBody body "{\"error\":\"unavailable\"}" `shouldBe` Left (ProviderError "unavailable")
