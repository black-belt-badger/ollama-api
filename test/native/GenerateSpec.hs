{-# LANGUAGE OverloadedStrings #-}

module GenerateSpec (spec) where

import Control.Exception (bracket_)
import Control.Monad (forM_)
import qualified Data.ByteString.Char8 as Char8
import qualified Data.ByteString.Lazy as LBS
import qualified Data.Text.Encoding as Text (decodeUtf8, encodeUtf8)
import GHC.Conc (disableAllocationLimit, enableAllocationLimit, setAllocationCounter)
import NativeTestSupport (checkJSON, fixtureModel, just, malformed, right)
import Ollama.Native.Contracts
import Ollama.Native.Framing (positiveByteCount)
import Ollama.Native.Operations
import StreamChecks
import Test.Hspec

spec :: Spec
spec = do
  describe "native Generate continuation" $ do
    it "replays terminal Generate context and distinguishes omission from an empty vector" $ do
      model <- fixtureModel
      let controls = defaultInferenceControls
          input = generateInput model "prompt" "" defaultGenerateOptions
          single tokens = prepareNativeGenerate controls Nothing tokens input
          stream tokens = prepareNativeGenerateStream controls Nothing tokens input
          prefix mode = "{\"model\":\"fixture\",\"prompt\":\"prompt\",\"system\":\"\",\"stream\":" <> mode
          done member = "{\"response\":\"end\",\"done\":true" <> member <> "}"
          contextOf = generateContext . inferenceReplyValue
      singleBody <- right (singleResponse (single Nothing) 200)
      streamRecord <- right (streamResponse (stream Nothing) 200)
      let singleContext raw = contextOf <$> interpretBody singleBody raw
          streamContext raw = do
            record <- streamRecord raw
            case record of
              Terminal final -> Right (contextOf final)
              Progress _ -> Left IncompleteSingle
      forM_ [("", Nothing), (",\"context\":[]", Just []),
             (",\"context\":[-9223372036854775808,0,9223372036854775807]", Just [minBound, 0, maxBound])] $
        \(member, expected) -> do
          singleContext (done member) `shouldBe` Right expected
          streamContext (done member) `shouldBe` Right expected
      forM_ [",\"context\":null", ",\"context\":{}", ",\"context\":[\"11\"]", ",\"context\":[1.25]",
             ",\"context\":[9223372036854775808]", ",\"context\":[-9223372036854775809]", ",\"context\":[],\"context\":[1]"] $
        \member -> do
          singleContext (done member) `shouldSatisfy` malformed
          streamContext (done member) `shouldSatisfy` malformed
      case streamRecord "{\"response\":\"part\",\"done\":false,\"context\":[99]}" of
        Right (Progress part) -> generateContent (inferenceReplyValue part) `shouldBe` "part"
        _ -> expectationFailure "expected Generate progress"
      resumedSingle <- right (singleContext (done ",\"context\":[11,22]"))
      resumedStream <- right (streamContext (done ",\"context\":[33,44]"))
      forM_ [(singleRequest (single Nothing), "false", ""), (streamRequest (stream Nothing), "true", ""),
             (singleRequest (single (Just [])), "false", ",\"context\":[]"),
             (streamRequest (stream (Just [])), "true", ",\"context\":[]"),
             (singleRequest (single resumedSingle), "false", ",\"context\":[11,22]"),
             (streamRequest (stream resumedStream), "true", ",\"context\":[33,44]")] $ \(request, mode, member) ->
        checkJSON request ConfiguredServer ConfiguredByExecutor "/api/generate" (JSONBytes (prefix mode <> member <> "}"))
      oldBody <- right (singleResponse (prepareGenerate ConfiguredServer input) 200)
      (generateContent . finalOutput <$> interpretBody oldBody (done ",\"context\":null")) `shouldBe` Right "end"

  describe "prepared Generate contract" $ do
    it "orders request fields by convention and preserves either order of checked options" $ do
      model <- fixtureModel
      schema <- right (validateObject "{ \"type\":\"object\" }")
      forM_ ["{\"seed\":42,\"temperature\":0.8}", "{\"temperature\":0.8,\"seed\":42}"] $ \optionBytes -> do
        options <- right (validateObject (LBS.toStrict optionBytes))
        let inference = InferenceOptions (Just (ThinkEnabled False)) (Just (SchemaFormat schema))
              (Just (KeepAliveString "5m")) (Just options) (Just (Logprobs (Just 2)))
            input = generateInput model "p" "s" (GenerateOptions inference (Just "tail") (Just False) ["\NUL"])
            expected mode = JSONBytes $
              "{\"model\":\"fixture\",\"prompt\":\"p\",\"suffix\":\"tail\",\"images\":[\"AA==\"],\"system\":\"s\",\"think\":false"
              <> ",\"stream\":" <> mode <> ",\"raw\":false,\"format\":{ \"type\":\"object\" },\"keep_alive\":\"5m\""
              <> ",\"options\":" <> optionBytes <> ",\"logprobs\":true,\"top_logprobs\":2}"
        snd (singleRequest (prepareGenerate ConfiguredServer input)) `shouldBe` expected "false"
        snd (streamRequest (prepareGenerateStream ConfiguredServer input)) `shouldBe` expected "true"

    it "validates present metrics in single and streamed replies and projects them at completion" $ do
      model <- fixtureModel
      let input = generateInput model "p" "" defaultGenerateOptions
          timestamp = "2023-08-04T08:52:19.385406455-07:00"
          createdAtMember time = "\"created_at\":\"" <> Text.encodeUtf8 time <> "\""
          metrics = "\"model\":\"fixture\"," <> createdAtMember timestamp <> ",\"done_reason\":\"stop\","
            <> "\"total_duration\":17,\"load_duration\":0,\"prompt_eval_count\":8,\"prompt_eval_cached_count\":3,"
            <> "\"prompt_eval_duration\":10,\"eval_count\":2,\"eval_duration\":4"
      body <- right (singleResponse (prepareGenerate ConfiguredServer input) 200)
      stream <- right (streamResponse (prepareGenerateStream ConfiguredServer input) 200)
      let single = interpretBody body
          record done member = "{\"response\":\"text\",\"done\":" <> done <> "," <> member <> "}"
          terminal = "{" <> metrics <> ",\"done\":true,\"response\":\"end\"}"
          expected = Metrics (Just "fixture") (Just timestamp) (Just "stop") (Just 17) (Just 0)
            (Just 8) (Just 3) (Just 10) (Just 2) (Just 4)
          absent = Metrics Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing
      (generateMetrics <$> single terminal) `shouldBe` Right expected
      (generateMetrics <$> single "{\"response\":\"end\",\"done\":true}") `shouldBe` Right absent
      forM_ [ timestamp, "2024-01-01T01:01:01Z", "2024-01-01T01:01:01+23:59", "2024-01-01T01:01:01-07"
            , "2024-01-01T01:01:01+05", "20240101T010101+05", "20230804T155219Z", "20230804T085219-0700", "20230804T085219,385406455-0700"
            , "2024-01-01T24:00:00.0000000000000Z", "20240101T240000,0000000000000-0700"
            , "2016-12-31T23:59:60Z", "2016-12-31T16:59:60-07", "20170101T054460,5000000000001+0545"
            ] $ \time -> do
        let reply = record "true" (createdAtMember time)
        (inferenceCreatedAt . generateMetrics <$> single reply) `shouldBe` Right (Just time)
        case stream reply of
          Right (Terminal final) -> inferenceCreatedAt (generateMetrics final) `shouldBe` Just time
          _ -> expectationFailure "expected completion with a valid timestamp"
        case stream (record "false" (createdAtMember time)) of
          Right (Progress part) -> generateContent part `shouldBe` "text"
          _ -> expectationFailure "expected progress with a valid timestamp"
      case stream "{\"eval_count\":2,\"done\":false,\"response\":\"delta\"}" of
        Right (Progress part) -> generateContent part `shouldBe` "delta"
        _ -> expectationFailure "expected progress with valid metrics"
      forM_ [ "\"total_duration\" : -1", "\"load_duration\" : 1.5", "\"prompt_eval_count\" : \"2\""
            , "\"prompt_eval_cached_count\" : -1", "\"prompt_eval_duration\" : null", "\"eval_count\" : true"
            , "\"eval_duration\" : 9223372036854775808", "\"model\" : 3", createdAtMember "yesterday"
            , createdAtMember "2024-01-01T01:01:01+99:99", createdAtMember "2024-01-01T01:01:01-24:00"
            , createdAtMember "2024-01-01T01:01:01+00:60", createdAtMember "2024-01-01T01:01:01+24"
            , createdAtMember "20230804T085219-2400", createdAtMember "20230804T085219+0060"
            , createdAtMember "20230804T085219-24", createdAtMember "20230230T085219Z"
            , createdAtMember "2024-01-01T24:00:00.0000000000001Z"
            , createdAtMember "20240101T240000,0000000000001-0700"
            , createdAtMember "2024-01-01T01:01:60Z", createdAtMember "2024-01-01T12:34:60Z"
            , createdAtMember "2016-12-31T23:59:60-07", createdAtMember "20170101T054560+0545"
            , createdAtMember "2016-12-30T23:59:60Z"
            ] $ \member -> do
        (() <$ single (record "true" member)) `shouldSatisfy` malformed
        (() <$ stream (record "true" member)) `shouldSatisfy` malformed
        (() <$ stream (record "false" member)) `shouldSatisfy` malformed

    it "bounds allocations for long fractional seconds and preserves the wire timestamp" $ do
      model <- fixtureModel
      policy <- just (positiveByteCount (64 * 1024))
      let input = generateInput model "p" "" defaultGenerateOptions
          fraction = "2023-08-04T08:52:19." <> Char8.replicate 16000 '9'
          timestamp = fraction <> "-07:00"
          endOfDay = "20240101T240000," <> Char8.replicate 16000 '0'
          record done time = "{\"response\":\"text\",\"done\":" <> done <> ",\"created_at\":\"" <> time <> "\"}"
          completion = inferenceCreatedAt . generateMetrics
      body <- right (singleResponse (prepareGenerate ConfiguredServer input) 200)
      stream <- right (streamResponse (prepareGenerateStream ConfiguredServer input) 200)
      let drive = interpretStream policy stream generateContent
            (\final -> Completed (maybe "" id (completion final)) Nothing) False
          line done time = record done time <> "\n"
          framedMalformed result = case result of
            ([], Left (ProtocolFailure (MalformedResponse _))) -> True
            _ -> False
      -- A per-thread allocation budget catches quadratic parsing independently of CI speed.
      bracket_ (setAllocationCounter (64 * 1024 * 1024) >> enableAllocationLimit) disableAllocationLimit $ do
        forM_ [timestamp, endOfDay <> "-0700"] $ \valid -> do
          let expected = Text.decodeUtf8 valid
          (completion <$> interpretBody body (record "true" valid)) `shouldBe` Right (Just expected)
          drive [line "false" valid <> line "true" valid]
            `shouldBe` (["text"], Right (Completed expected Nothing))
        forM_ [fraction <> "x-07:00", fraction <> "+00:60", endOfDay <> "1-0700"] $ \invalid -> do
          (() <$ interpretBody body (record "true" invalid)) `shouldSatisfy` malformed
          drive [line "false" invalid] `shouldSatisfy` framedMalformed
          drive [line "true" invalid] `shouldSatisfy` framedMalformed

    it "rejects malformed requested logprobs without projecting unsolicited logprobs" $ do
      model <- fixtureModel
      let requested = defaultInferenceOptions {inferenceLogprobs = Just (Logprobs (Just 2))}
          input inference = generateInput model "p" "" (defaultGenerateOptions {generateInferenceOptions = inference})
          single inference = singleResponse (prepareGenerate ConfiguredServer (input inference)) 200
          stream inference = streamResponse (prepareGenerateStream ConfiguredServer (input inference)) 200
      requestedBody <- right (single requested)
      defaultBody <- right (single defaultInferenceOptions)
      requestedRecord <- right (stream requested)
      defaultRecord <- right (stream defaultInferenceOptions)
      let singleLogs body = fmap (generateLogprobs . finalOutput) . interpretBody body
          streamLogs record = fmap (\event -> case event of
            Progress part -> generateLogprobs part
            Terminal final -> generateLogprobs (finalOutput final)) . record
          terminal value = "{\"response\":\"end\",\"done\":true,\"logprobs\":" <> value <> "}"
          progress value = "{\"response\":\"\",\"done\":false,\"logprobs\":" <> value <> "}"
          valid = "[{\"token\":\"delta\",\"logprob\":-0.25,\"bytes\":[0,255],"
            <> "\"top_logprobs\":[{\"token\":\"other\",\"logprob\":-1}]},{\"token\":\"\",\"logprob\":0}]"
          logs = [Logprob (TokenProbability "delta" (-0.25) (Just [0,255])) [TokenProbability "other" (-1) Nothing]
                 , Logprob (TokenProbability "" 0 Nothing) []]
      singleLogs requestedBody (terminal valid) `shouldBe` Right logs
      streamLogs requestedRecord (progress valid) `shouldBe` Right logs
      streamLogs requestedRecord (terminal valid) `shouldBe` Right logs
      singleLogs requestedBody "{\"response\":\"\",\"done\":true}" `shouldBe` Right []
      streamLogs requestedRecord (terminal "[]") `shouldBe` Right []
      singleLogs defaultBody (terminal valid) `shouldBe` Right []
      forM_ [ "null", "{}", "[null]", "[{\"logprob\":-1}]", "[{\"token\":\"x\"}]"
            , "[{\"token\":\"x\",\"logprob\":\"-1\"}]", "[{\"token\":\"x\",\"logprob\":0.1}]"
            , "[{\"token\":\"x\",\"logprob\":-1e400}]", "[{\"token\":\"x\",\"logprob\":0,\"bytes\":[256]}]"
            , "[{\"token\":\"x\",\"logprob\":0,\"bytes\":null}]"
            , "[{\"token\":\"x\",\"logprob\":0,\"top_logprobs\":null}]"
            , "[{\"token\":\"x\",\"logprob\":0,\"top_logprobs\":[{\"token\":\"ok\",\"logprob\":0},{\"token\":\"bad\"}]}]"
            ] $ \value -> do
        singleLogs requestedBody (terminal value) `shouldSatisfy` malformed
        streamLogs requestedRecord (progress value) `shouldSatisfy` malformed
        singleLogs defaultBody (terminal value) `shouldBe` Right []
        streamLogs defaultRecord (progress value) `shouldBe` Right []
      singleLogs defaultBody (terminal "[{\"token\":\"x\",\"token\":\"y\",\"logprob\":0}]") `shouldSatisfy` malformed

    it "requires response text for prompted configured-server single replies" $ do
      model <- fixtureModel
      let input = generateInput model "prompt" "" defaultGenerateOptions
          native = prepareNativeGenerate defaultInferenceControls Nothing Nothing input
          content = generateContent . finalOutput
      configured <- right (singleResponse (prepareGenerate ConfiguredServer input) 200)
      enriched <- right (singleResponse native 200)
      cloud <- right (singleResponse (prepareGenerate OllamaCloud input) 200)
      let configuredDecoders =
            [ fmap content . interpretBody configured
            , fmap (content . nativeGenerateCompletion . inferenceReplyValue) . interpretBody enriched
            ]
          cloudDecoder = fmap content . interpretBody cloud
          missing = "{\"done\":true}"
      forM_ (cloudDecoder : configuredDecoders) $ \decode -> do
        forM_ [("\"hello\"", "hello"), ("\"\"", "")] $ \(wire, expected) ->
          decode ("{\"done\":true,\"response\":" <> wire <> "}") `shouldBe` Right expected
        decode "{\"done\":true,\"response\":null}" `shouldSatisfy` malformed
        decode "{\"done\":false,\"response\":\"part\"}" `shouldBe` Left IncompleteSingle
      forM_ configuredDecoders $ \decode -> do
        decode missing `shouldSatisfy` malformed
        decode "{\"done\":true,\"done_reason\":\"load\"}" `shouldSatisfy` malformed
      cloudDecoder missing `shouldBe` Right ""
      let whitespace = generateInput model " " "" defaultGenerateOptions
      whitespaceBody <- right (singleResponse (prepareGenerate ConfiguredServer whitespace) 200)
      (() <$ interpretBody whitespaceBody missing) `shouldSatisfy` malformed

    it "keeps the terminal text fallback for explicit Cloud references on a configured server" $ do
      let references =
            [ ("kimi-k2.5:cloud", True)
            , ("kimi-k2.5:32b-cloud", True)
            , (" registry.example.test:5000/team/kimi-k2.5:32b: CLOUD\x0085", True)
            , ("kimi-k2.5:32b-CLOUD", True)
            , ("kimi-k2.5-cloud", False)
            , ("registry.example.test:5000/team/kimi-k2.5-cloud", False)
            , ("kimi-k2.5:32b:local", False)
            , ("kimi-k2.5:local:cloud", False)
            , ("kimi-k2.5:32b-cloud:cloud", False)
            , ("kimi-k2.5:cloud-cloud", False)
            ]
          reply part = (generateContent part, generateThinking part)
          omitted = "{\"done\":true,\"thinking\":\"plan\"}"
      forM_ references $ \(reference, proxied) -> do
        model <- just (mkModel reference)
        let input = generateInput model "prompt" "" defaultGenerateOptions
            basic = prepareGenerate ConfiguredServer input
            native = prepareNativeGenerate defaultInferenceControls Nothing Nothing input
            wire = JSONBytes ("{\"model\":\"" <> LBS.fromStrict (Text.encodeUtf8 reference)
              <> "\",\"prompt\":\"prompt\",\"system\":\"\",\"stream\":false}")
        forM_ [singleRequest basic, singleRequest native] $ \request ->
          checkJSON request ConfiguredServer ConfiguredByExecutor "/api/generate" wire
        basicBody <- right (singleResponse basic 200)
        nativeBody <- right (singleResponse native 200)
        forM_ [ fmap (reply . finalOutput) . interpretBody basicBody
              , fmap (reply . finalOutput . nativeGenerateCompletion . inferenceReplyValue) . interpretBody nativeBody
              ] $ \decode -> do
          if proxied
            then decode omitted `shouldBe` Right ("", Just "plan")
            else decode omitted `shouldSatisfy` malformed
          decode "{\"done\":true,\"response\":\"\"}" `shouldBe` Right ("", Nothing)
          decode "{\"done\":true,\"response\":null}" `shouldSatisfy` malformed
          decode "{\"done\":false,\"thinking\":\"plan\"}" `shouldSatisfy` malformed

    it "accepts empty or omitted terminal text for Generate residency and streams" $ do
      model <- fixtureModel
      let probeInput inference =
            generateInput model "" "" (defaultGenerateOptions {generateInferenceOptions = inference})
          operation = prepareGenerate ConfiguredServer . probeInput
          completion final = (generateContent (finalOutput final), doneReason (generateMetrics final))
          unloadOptions = defaultInferenceOptions {inferenceKeepAlive = Just UnloadImmediately}
          load = operation defaultInferenceOptions
          unload = operation unloadOptions
      snd (singleRequest load) `shouldBe` JSONBytes
        "{\"model\":\"fixture\",\"prompt\":\"\",\"system\":\"\",\"stream\":false}"
      snd (singleRequest unload) `shouldBe` JSONBytes
        "{\"model\":\"fixture\",\"prompt\":\"\",\"system\":\"\",\"stream\":false,\"keep_alive\":0}"
      forM_ [(defaultInferenceOptions, "load"), (unloadOptions, "unload")] $ \(options, reason) -> do
        basic <- right (singleResponse (operation options) 200)
        native <- right (singleResponse
          (prepareNativeGenerate defaultInferenceControls Nothing Nothing (probeInput options)) 200)
        let terminal member = "{\"done\":true,\"done_reason\":\"" <> Text.encodeUtf8 reason <> "\"" <> member <> "}"
        forM_ [ fmap completion . interpretBody basic
              , fmap (completion . nativeGenerateCompletion . inferenceReplyValue) . interpretBody native
              ] $ \decode -> do
          forM_ ["", ",\"response\":\"\""] $ \member ->
            decode (terminal member) `shouldBe` Right ("", Just reason)
          decode (terminal ",\"response\":null") `shouldSatisfy` malformed
      let input = generateInput model "p" "" defaultGenerateOptions
      record <- right (streamResponse (prepareGenerateStream ConfiguredServer input) 200)
      nativeRecord <- right (streamResponse (prepareNativeGenerateStream defaultInferenceControls Nothing Nothing input) 200)
      let content event = case event of
            Progress part -> Left (generateContent part)
            Terminal final -> Right (completion final)
          nativeContent event = case event of
            Progress part -> content (Progress (inferenceReplyValue part))
            Terminal final -> content (Terminal (nativeGenerateCompletion (inferenceReplyValue final)))
      forM_ [fmap content . record, fmap nativeContent . nativeRecord] $ \decode -> do
        decode "{\"response\":\"part\",\"done\":false}" `shouldBe` Right (Left "part")
        forM_ [("", ""), (",\"response\":\"\"", ""), (",\"response\":\"end\"", "end")] $ \(member, expected) ->
          decode ("{\"done\":true" <> member <> "}") `shouldBe` Right (Right (expected, Nothing))
        forM_ ["{\"response\":null,\"done\":true}", "{\"done\":false}"] $ \bytes ->
          decode bytes `shouldSatisfy` malformed

    it "accepts provider error context and rejects contradictory Generate fields" $ do
      model <- fixtureModel
      let input = generateInput model "p" "" defaultGenerateOptions
      body <- right (singleResponse (prepareGenerate ConfiguredServer input) 200)
      stream <- right (streamResponse (prepareGenerateStream ConfiguredServer input) 200)
      let single bytes = () <$ interpretBody body bytes
          record bytes = () <$ stream bytes
          errorReply = "{\"error\":\"model stopped\",\"model\":\"fixture\",\"created_at\":\"2023-08-04T15:52:19Z\",\"status\":500,\"trace_id\":\"trace\"}"
      forM_ [single, record] $ \decode -> do
        decode errorReply `shouldBe` Left (ProviderError "model stopped")
        forM_ ["\"done\":false", "\"done_reason\":\"stop\"", "\"response\":\"\"", "\"thinking\":\"plan\""
              , "\"context\":[]", "\"tool_calls\":[]", "\"eval_count\":0", "\"logprobs\":[]"] $ \member ->
          decode ("{\"error\":\"model stopped\"," <> member <> "}") `shouldSatisfy` malformed

    it "uses done to classify Generate records and preserves unknown terminal reasons" $ do
      model <- fixtureModel
      let input = generateInput model "p" "" defaultGenerateOptions
          progress = "{\"done_reason\":\"future\",\"done\":false,\"response\":\"delta\"}"
          terminal = "{\"response\":\"\",\"done\":true,\"done_reason\":\"future\"}"
      body <- right (singleResponse (prepareGenerate ConfiguredServer input) 200)
      stream <- right (streamResponse (prepareGenerateStream ConfiguredServer input) 200)
      (() <$ interpretBody body progress) `shouldBe` Left IncompleteSingle
      (doneReason . generateMetrics <$> interpretBody body terminal) `shouldBe` Right (Just "future")
      case (stream progress, stream terminal) of
        (Right (Progress part), Right (Terminal final)) -> do
          generateContent part `shouldBe` "delta"
          doneReason (generateMetrics final) `shouldBe` Just "future"
        _ -> expectationFailure "expected progress and terminal Generate records"
      (() <$ stream "{\"response\":\"delta\",\"done\":false,\"done_reason\":1}") `shouldSatisfy` malformed
      (() <$ stream "{\"response\":\"delta\",\"done\":false,\"done_reason\":null}") `shouldSatisfy` malformed
