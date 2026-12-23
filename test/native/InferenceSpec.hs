{-# LANGUAGE OverloadedStrings #-}

module InferenceSpec (spec) where

import Control.Monad (forM_)
import Data.Aeson (eitherDecodeStrict')
import qualified Data.ByteString.Lazy as LBS
import qualified Data.Text.Encoding as Text (encodeUtf8)
import NativeTestSupport (checkJSON, checkOnly200, fixtureModel, just, malformed, right)
import qualified Ollama.Chat as LegacyChat
import Ollama.Native.Contracts
import Ollama.Native.Operations
import Test.Hspec

spec :: Spec
spec = do
  describe "native inference field conformance" $ do
    it "preserves valid wire offsets in single and terminal Chat metrics" $ do
      model <- fixtureModel
      let chat = chatInput model [userMessage "prompt"] defaultChatOptions
          wire stamp = "{\"message\":{\"role\":\"assistant\",\"content\":\"ok\"},\"done\":true,\"created_at\":\""
            <> Text.encodeUtf8 stamp <> "\"}"
      body <- right (singleResponse (prepareChat ConfiguredServer chat) 200)
      stream <- right (streamResponse (prepareChatStream ConfiguredServer chat) 200)
      forM_ ["2024-01-01T01:01:01-07", "2024-01-01T01:01:01+05", "2016-12-31T16:59:60-07",
             "2024-01-01T01:01:01-07:00", "2024-01-01T01:01:01Z"] $ \stamp -> do
        (inferenceCreatedAt . chatMetrics <$> interpretBody body (wire stamp)) `shouldBe` Right (Just stamp)
        case stream (wire stamp) of
          Right (Terminal reply) -> inferenceCreatedAt (chatMetrics reply) `shouldBe` Just stamp
          _ -> expectationFailure "expected terminal Chat metrics"
      forM_ ["2024-01-01T01:01:01+24", "2024-01-01T01:01:01-0x"] $ \stamp -> do
        (() <$ interpretBody body (wire stamp)) `shouldSatisfy` malformed
        (() <$ stream (wire stamp)) `shouldSatisfy` malformed

    it "keeps previous inference bytes and binds runner, truncate, shift and template to both modes" $ do
      model <- fixtureModel
      runner <- just (nonEmptyText "llama.cpp")
      template <- just (nonEmptyText "{{ .Prompt }}\n")
      let defaults = defaultInferenceControls
          controls = InferenceControls (Just runner) (Just False) (Just True)
          chat = chatInput model [userMessage "prompt"] defaultChatOptions
          generate = generateInput model "prompt" "system" defaultGenerateOptions
          chatPrefix = "{\"model\":\"fixture\",\"messages\":[{\"role\":\"user\",\"content\":\"prompt\"}],\"stream\":"
          genPrefix = "{\"model\":\"fixture\",\"prompt\":\"prompt\",\"system\":\"system\",\"stream\":"
          controlsBytes = ",\"runner\":\"llama.cpp\",\"truncate\":false,\"shift\":true"
          templateBytes = ",\"template\":\"{{ .Prompt }}\\n\""
      singleRequest (prepareNativeChat defaults Nothing chat) `shouldBe` singleRequest (prepareChat ConfiguredServer chat)
      streamRequest (prepareNativeChatStream defaults Nothing chat) `shouldBe` streamRequest (prepareChatStream ConfiguredServer chat)
      singleRequest (prepareNativeGenerate defaults Nothing Nothing generate)
        `shouldBe` singleRequest (prepareGenerate ConfiguredServer generate)
      streamRequest (prepareNativeGenerateStream defaults Nothing Nothing generate)
        `shouldBe` streamRequest (prepareGenerateStream ConfiguredServer generate)
      forM_ [(singleRequest (prepareNativeChat controls Nothing chat), "false"),
             (streamRequest (prepareNativeChatStream controls Nothing chat), "true")] $ \(request, mode) ->
        checkJSON request ConfiguredServer ConfiguredByExecutor "/api/chat" (JSONBytes (chatPrefix <> mode <> controlsBytes <> "}"))
      forM_ [(singleRequest (prepareNativeGenerate controls (Just template) Nothing generate), "false"),
             (streamRequest (prepareNativeGenerateStream controls (Just template) Nothing generate), "true")] $ \(request, mode) ->
        checkJSON request ConfiguredServer ConfiguredByExecutor "/api/generate"
          (JSONBytes (genPrefix <> mode <> controlsBytes <> templateBytes <> "}"))

    it "checks the configured-server top_logprobs range without changing request bytes" $ do
      model <- fixtureModel
      forM_ [(Nothing, "", Right ()), (Just 0, ",\"top_logprobs\":0", Right ()),
             (Just 20, ",\"top_logprobs\":20", Right ()),
             (Just 21, ",\"top_logprobs\":21", Left (TooManyLogprobAlternatives 21))] $
        \(count, encoded, checked) -> do
          let settings = defaultInferenceOptions {inferenceLogprobs = Just (Logprobs count)}
              chat = chatInput model [] (defaultChatOptions {chatInferenceOptions = settings})
              gen = generateInput model "p" "" (defaultGenerateOptions {generateInferenceOptions = settings})
              controls = defaultInferenceControls
              chatPrefix = "{\"model\":\"fixture\",\"messages\":[],\"stream\":"
              genPrefix = "{\"model\":\"fixture\",\"prompt\":\"p\",\"system\":\"\",\"stream\":"
          validateConfiguredChat chat `shouldBe` checked
          validateConfiguredGenerate Nothing Nothing gen `shouldBe` checked
          forM_ [(snd (singleRequest (prepareNativeChat controls Nothing chat)), chatPrefix, "false"),
                 (snd (streamRequest (prepareNativeChatStream controls Nothing chat)), chatPrefix, "true"),
                 (snd (singleRequest (prepareNativeGenerate controls Nothing Nothing gen)), genPrefix, "false"),
                 (snd (streamRequest (prepareNativeGenerateStream controls Nothing Nothing gen)), genPrefix, "true"),
                 (snd (singleRequest (prepareChat OllamaCloud chat)), chatPrefix, "false"),
                 (snd (streamRequest (prepareGenerateStream OllamaCloud gen)), genPrefix, "true")] $
            \(body, prefix, mode) ->
              body `shouldBe` JSONBytes (prefix <> mode <> ",\"logprobs\":true" <> encoded <> "}")

    it "retains raw and insertion wire behavior while exposing local conflicts in both modes" $ do
      model <- fixtureModel
      template <- just (nonEmptyText "{{ .Prompt }}")
      let defaults = defaultInferenceControls
          generate raw suffix = generateInput model "p" "system" (GenerateOptions
            defaultInferenceOptions suffix (Just raw) [])
          request inputs ending = "{\"model\":\"fixture\",\"prompt\":\"p\"" <> inputs <> ",\"stream\":" <> ending
      -- The pinned handler checks raw template and len(context) before
      -- templating. Only the non-raw insertion branch consumes the suffix.
      forM_
        [ (generate True Nothing, Nothing, Nothing, Right (), "", ",\"raw\":true")
        , (generate True (Just ""), Nothing, Just [], Right (), ",\"suffix\":\"\"", ",\"raw\":true,\"context\":[]")
        , (generate True Nothing, Just template, Nothing, Left RawGenerateTemplate, "",
            ",\"raw\":true,\"template\":\"{{ .Prompt }}\"")
        , (generate True Nothing, Nothing, Just [7], Left RawGenerateContext, "", ",\"raw\":true,\"context\":[7]")
        , (generate True (Just "end"), Nothing, Nothing, Left RawGenerateSuffix, ",\"suffix\":\"end\"", ",\"raw\":true")
        , (generate False (Just "end"), Nothing, Nothing, Right (), ",\"suffix\":\"end\",\"system\":\"system\"", ",\"raw\":false")
        , (generate False Nothing, Nothing, Nothing, Right (), ",\"system\":\"system\"", ",\"raw\":false")
        , (generate False Nothing, Nothing, Just [], Right (), ",\"system\":\"system\"", ",\"raw\":false,\"context\":[]")
        ] $ \(input, override, continuation, validation, fields, options) -> do
          validateConfiguredGenerate override continuation input `shouldBe` validation
          checkJSON (singleRequest (prepareNativeGenerate defaults override continuation input))
            ConfiguredServer ConfiguredByExecutor "/api/generate" (JSONBytes (request fields ("false" <> options <> "}")))
          checkJSON (streamRequest (prepareNativeGenerateStream defaults override continuation input))
            ConfiguredServer ConfiguredByExecutor "/api/generate" (JSONBytes (request fields ("true" <> options <> "}")))
      snd (singleRequest (prepareGenerate OllamaCloud (generate True (Just "end"))))
        `shouldBe` JSONBytes (request ",\"suffix\":\"end\"" "false,\"raw\":true}")

    it "preserves the runner sent for explicit Cloud references on configured-server inference" $ do
      model <- just (mkModel "fixture:cloud")
      runner <- just (nonEmptyText " llama.cpp ")
      prompt <- just (nonEmptyText "p")
      let controls = defaultInferenceControls {inferenceRunner = Just runner}
          chat = chatInput model [] defaultChatOptions
          generate = generateInput model "p" "" defaultGenerateOptions
      embed <- right (embedInput model (TextInput (TextOne prompt)) defaultEmbedOptions)
      embedOperation <- right (prepareEmbedWithRunner runner embed)
      forM_
        [ ("/api/chat", singleRequest (prepareNativeChat controls Nothing chat),
            "{\"model\":\"fixture:cloud\",\"messages\":[],\"stream\":false")
        , ("/api/generate", streamRequest (prepareNativeGenerateStream controls Nothing Nothing generate),
            "{\"model\":\"fixture:cloud\",\"prompt\":\"p\",\"system\":\"\",\"stream\":true")
        , ("/api/embed", singleRequest embedOperation, "{\"model\":\"fixture:cloud\",\"input\":\"p\"")
        ] $ \(path, request, prefix) ->
          checkJSON request ConfiguredServer ConfiguredByExecutor path (JSONBytes (prefix <> ",\"runner\":\" llama.cpp \"}"))

    it "checks explicit alternative ceilings in single and streamed Chat and Generate replies" $ do
      model <- fixtureModel
      forM_ [ConfiguredServer, OllamaCloud] $ \destination ->
        forM_ [(Nothing, [True, True, True]), (Just 0, [True, False, False]), (Just 1, [True, True, False])] $
          \(limit, accepted) -> do
            let settings = defaultInferenceOptions {inferenceLogprobs = Just (Logprobs limit)}
                chat = chatInput model [] (defaultChatOptions {chatInferenceOptions = settings})
                gen = generateInput model "p" "" (defaultGenerateOptions {generateInferenceOptions = settings})
                top = "{\"token\":\"alt\",\"logprob\":-1}"
                received suffix = ",\"logprobs\":[{\"token\":\"generated\",\"logprob\":0" <> suffix <> "}]}"
                replies = ["}", received (",\"top_logprobs\":[" <> top <> "]"),
                           received (",\"top_logprobs\":[" <> top <> "," <> top <> "]")]
                terminal prefix = map (("{" <> prefix <> "\"done\":true") <>) replies
                progress prefix = map (("{" <> prefix <> "\"done\":false") <>) replies
                chatFields = "\"message\":{\"role\":\"assistant\"},"
                genFields = "\"response\":\"x\","
                succeeded = either (const False) (const True)
            chatBody <- right (singleResponse (prepareChat destination chat) 200)
            genBody <- right (singleResponse (prepareGenerate destination gen) 200)
            chatStream <- right (streamResponse (prepareChatStream destination chat) 200)
            genStream <- right (streamResponse (prepareGenerateStream destination gen) 200)
            forM_ [ map (succeeded . interpretBody chatBody) (terminal chatFields)
                  , map (succeeded . interpretBody genBody) (terminal genFields)
                  , map (succeeded . chatStream) (progress chatFields)
                  , map (succeeded . chatStream) (terminal chatFields)
                  , map (succeeded . genStream) (progress genFields)
                  , map (succeeded . genStream) (terminal genFields)] $
              (\results -> results `shouldBe` accepted)
            forM_ ["{\"done\":true}", "{\"done\":true,\"logprobs\":[{\"token\":\"x\",\"logprob\":0}]}"] $
              \raw -> do
                succeeded (chatStream raw) `shouldBe` True
                succeeded (genStream raw) `shouldBe` True

    it "encodes custom Chat tools and explicit empty replacements in both modes" $ do
      model <- fixtureModel
      name <- just (nonEmptyText "lookup")
      parameters <- right (validateObject "{ \"type\":\"object\", \"properties\":{} }")
      items <- right (eitherDecodeStrict' "[{\"kind\":\"query\"},true,7,null]")
      let controls = defaultInferenceControls
          function = ToolDefinition name (Just "Find") parameters
          nativeFunction = Just (NativeToolFunction (Just "lookup") (Just "Find") (Just parameters))
          chat = chatInput model [userMessage "prompt"] (ChatOptions defaultInferenceOptions [function])
          tools = Just [NativeToolDefinition "query" (Just items) nativeFunction,
                        NativeToolDefinition "function" Nothing nativeFunction]
          functionBytes = "\"function\":{\"name\":\"lookup\",\"description\":\"Find\","
            <> "\"parameters\":{ \"type\":\"object\", \"properties\":{} }}"
          prefix mode = "{\"model\":\"fixture\",\"messages\":[{\"role\":\"user\",\"content\":\"prompt\"}],\"stream\":" <> mode
          standard = "{\"type\":\"function\"," <> functionBytes <> "}"
      forM_ [(singleRequest (prepareNativeChat controls tools chat),
              singleRequest (prepareNativeChat controls (Just []) chat),
              singleRequest (prepareNativeChat controls Nothing chat),
              singleRequest (prepareChat ConfiguredServer chat), "false"),
             (streamRequest (prepareNativeChatStream controls tools chat),
              streamRequest (prepareNativeChatStream controls (Just []) chat),
              streamRequest (prepareNativeChatStream controls Nothing chat),
              streamRequest (prepareChatStream ConfiguredServer chat), "true")] $ \(native, empty, unchanged, legacy, mode) -> do
        checkJSON native ConfiguredServer ConfiguredByExecutor "/api/chat" $ JSONBytes
          (prefix mode <> ",\"tools\":[{\"type\":\"query\",\"items\":[{\"kind\":\"query\"},true,7,null],"
            <> functionBytes <> "}," <> standard <> "]}")
        unchanged `shouldBe` legacy
        checkJSON legacy ConfiguredServer ConfiguredByExecutor "/api/chat" (JSONBytes (prefix mode <> ",\"tools\":[" <> standard <> "]}"))
        checkJSON empty ConfiguredServer ConfiguredByExecutor "/api/chat" (JSONBytes (prefix mode <> ",\"tools\":[]}"))

    it "encodes template-only Chat tools with omitted or empty function names in both modes" $ do
      model <- fixtureModel
      items <- right (eitherDecodeStrict' "[{\"kind\":\"query\"}]")
      let controls = defaultInferenceControls
          chat = chatInput model [] defaultChatOptions
          tool function = Just [NativeToolDefinition "query" (Just items) function]
          prefix mode = "{\"model\":\"fixture\",\"messages\":[],\"stream\":" <> mode
            <> ",\"tools\":[{\"type\":\"query\",\"items\":[{\"kind\":\"query\"}]"
      forM_ [(Nothing, ""),
             (Just (NativeToolFunction Nothing (Just "Find") Nothing), ",\"function\":{\"description\":\"Find\"}"),
             (Just (NativeToolFunction (Just "") Nothing Nothing), ",\"function\":{\"name\":\"\"}")] $
        \(function, member) -> do
          checkJSON (singleRequest (prepareNativeChat controls (tool function) chat)) ConfiguredServer ConfiguredByExecutor "/api/chat"
            (JSONBytes (prefix "false" <> member <> "}]}"))
          checkJSON (streamRequest (prepareNativeChatStream controls (tool function) chat)) ConfiguredServer ConfiguredByExecutor "/api/chat"
            (JSONBytes (prefix "true" <> member <> "}]}"))

    it "reads remote-backed Chat and Generate identities in single, progress and terminal records" $ do
      model <- fixtureModel
      let options = defaultInferenceControls
          generate = generateInput model "prompt" "" defaultGenerateOptions
          chat = chatInput model [userMessage "prompt"] defaultChatOptions
          metadata = "\"model\":\"fixture\",\"remote_model\":\"original\",\"remote_host\":\"https://example.test\","
            <> "\"created_at\":\"2026-01-02T03:04:05.123Z\","
          genDone = "{" <> metadata <> "\"response\":\"end\",\"done\":true,\"eval_count\":3}"
          chatDone = "{" <> metadata <> "\"message\":{\"role\":\"assistant\",\"content\":\"end\"},\"done\":true}"
          origin record = (inferenceReplyModel record, inferenceReplyCreatedAt record,
            inferenceRemoteModel record, inferenceRemoteHost record)
          expected = (Just "fixture", Just "2026-01-02T03:04:05.123Z", Just "original", Just "https://example.test")
      generateSingle <- right (singleResponse (prepareNativeGenerate options Nothing Nothing generate) 200)
      chatSingle <- right (singleResponse (prepareNativeChat options Nothing chat) 200)
      generateFinal <- right (interpretBody generateSingle genDone)
      chatFinal <- right (interpretBody chatSingle chatDone)
      origin generateFinal `shouldBe` expected
      origin chatFinal `shouldBe` expected
      evalCount (generateMetrics (nativeGenerateCompletion (inferenceReplyValue generateFinal))) `shouldBe` Just 3
      chatContent (finalMessage (inferenceReplyValue chatFinal)) `shouldBe` "end"
      generateStream <- right (streamResponse (prepareNativeGenerateStream options Nothing Nothing generate) 200)
      chatStream <- right (streamResponse (prepareNativeChatStream options Nothing chat) 200)
      case (generateStream ("{" <> metadata <> "\"response\":\"part\",\"done\":false}"), generateStream genDone) of
        (Right (Progress part), Right (Terminal final)) -> do
          origin part `shouldBe` expected
          origin final `shouldBe` expected
          generateContent (inferenceReplyValue part) `shouldBe` "part"
        _ -> expectationFailure "expected Generate progress and terminal records"
      case (chatStream ("{" <> metadata <> "\"message\":{\"role\":\"assistant\",\"content\":\"part\"},\"done\":false}"),
            chatStream chatDone) of
        (Right (Progress part), Right (Terminal final)) -> do
          origin part `shouldBe` expected
          origin final `shouldBe` expected
          chatContent (inferenceReplyValue part) `shouldBe` "part"
        _ -> expectationFailure "expected Chat progress and terminal records"
      local <- right (interpretBody generateSingle "{\"done\":true,\"response\":\"\"}")
      origin local `shouldBe` (Nothing, Nothing, Nothing, Nothing)
      let malformedRemote = "{\"done\":true,\"response\":\"\",\"remote_host\":[\"https://example.test\"]}"
      (const () <$> interpretBody generateSingle malformedRemote) `shouldSatisfy` malformed
      let malformedChatRemote = "{\"done\":true,\"message\":{\"role\":\"assistant\",\"content\":\"\"},\"remote_host\":[\"https://example.test\"]}"
      (const () <$> interpretBody chatSingle malformedChatRemote) `shouldSatisfy` malformed
      oldGenerate <- right (singleResponse (prepareGenerate ConfiguredServer generate) 200)
      oldChat <- right (singleResponse (prepareChat ConfiguredServer chat) 200)
      (doneReason . generateMetrics <$> interpretBody oldGenerate malformedRemote) `shouldBe` Right Nothing
      (doneReason . chatMetrics <$> interpretBody oldChat malformedChatRemote) `shouldBe` Right Nothing

    it "projects remote-backed Chat and Generate status errors and sign-in errors" $ do
      model <- fixtureModel
      let controls = defaultInferenceControls
          chat = prepareNativeChat controls Nothing (chatInput model [userMessage "prompt"] defaultChatOptions)
          generate = prepareNativeGenerate controls Nothing Nothing (generateInput model "prompt" "" defaultGenerateOptions)
          remoteFailure = "{\"StatusCode\":429,\"Status\":\"429 Too Many Requests\",\"error\":\"rate limited\"}"
      (const () <$> singleResponse chat 429) `shouldBe` Left (UnexpectedStatus 429)
      (const () <$> singleResponse generate 429) `shouldBe` Left (UnexpectedStatus 429)
      decodeNativeError remoteFailure `shouldBe` Right (NativeError "rate limited" (Just 429) (Just "429 Too Many Requests") Nothing)
      decodeNativeError "{\"error\":\"unauthorized\",\"signin_url\":\"https://example.test/sign-in\"}"
        `shouldBe` Right (NativeError "unauthorized" Nothing Nothing (Just "https://example.test/sign-in"))
      decodeNativeError "{\"error\":\"plain error\",\"status\":503}"
        `shouldBe` Right (NativeError "plain error" Nothing Nothing Nothing)
      forM_ ["200", "600", "-1", "400.5", "1e70000", "\"503\"", "null", "503,\"StatusCode\":400"] $ \invalid ->
        decodeNativeError ("{\"error\":\"failed\",\"StatusCode\":" <> invalid <> "}") `shouldSatisfy` malformed
      forM_ ["429", "null"] $ \invalid ->
        decodeNativeError ("{\"error\":\"failed\",\"StatusCode\":429,\"Status\":" <> invalid <> "}") `shouldSatisfy` malformed

  describe "prepared inference" $ do
    it "retains the legacy Chat endpoint accessors" $
      (LegacyChat.chatMethod, LegacyChat.chatPath, LegacyChat.chatContentType, LegacyChat.chatSuccessStatus)
        `shouldBe` ("POST", "/api/chat", "application/json", 200)

    it "binds exact bytes, destination, status and single/stream mode for both endpoints" $ do
      model <- fixtureModel
      let chat = chatInput model [userMessage "Say hello"] defaultChatOptions
          generate = generateInput model "Say hello" "" defaultGenerateOptions
          chatSingle = prepareChat ConfiguredServer chat
          chatStream = prepareChatStream OllamaCloud chat
          generateSingle = prepareGenerate OllamaCloud generate
          generateStream = prepareGenerateStream ConfiguredServer generate
          chatPrefix = "{\"model\":\"fixture\",\"messages\":[{\"role\":\"user\",\"content\":\"Say hello\"}],\"stream\":"
          genPrefix = "{\"model\":\"fixture\",\"prompt\":\"Say hello\",\"system\":\"\",\"stream\":"
      forM_ [(ConfiguredServer, ConfiguredByExecutor), (OllamaCloud, DirectCloudBearer)] $ \(destination, identity) -> do
        let single = prepareChat destination chat
            stream = prepareChatStream destination chat
        checkJSON (singleRequest single) destination identity "/api/chat" (JSONBytes (chatPrefix <> "false}"))
        checkJSON (streamRequest stream) destination identity "/api/chat" (JSONBytes (chatPrefix <> "true}"))
        (() <$ singleResponse single 200) `shouldBe` Right ()
        (() <$ streamResponse stream 200) `shouldBe` Right ()
        checkOnly200 single
        (() <$ streamResponse stream 201) `shouldBe` Left (UnexpectedStatus 201)
      checkJSON (singleRequest generateSingle) OllamaCloud DirectCloudBearer "/api/generate" (JSONBytes (genPrefix <> "false}"))
      checkJSON (streamRequest generateStream) ConfiguredServer ConfiguredByExecutor "/api/generate" (JSONBytes (genPrefix <> "true}"))

      (const () <$> singleResponse generateSingle 404) `shouldBe` Left (UnexpectedStatus 404)

      chatBody <- right (singleResponse chatSingle 200)
      completedChat <- right (interpretBody chatBody "{\"message\":{\"role\":\"assistant\",\"content\":\"Hello!\"},\"done\":true,\"eval_count\":2}")
      (chatContent (finalMessage completedChat), evalCount (chatMetrics completedChat)) `shouldBe` ("Hello!", Just 2)

      generateBody <- right (singleResponse generateSingle 200)
      completedGenerate <- right (interpretBody generateBody "{\"response\":\"Hello!\",\"done\":true,\"total_duration\":17}")
      (generateContent (finalOutput completedGenerate), totalDuration (generateMetrics completedGenerate))
        `shouldBe` ("Hello!", Just 17)

      decodeChatRecord <- right (streamResponse chatStream 200)
      case (decodeChatRecord "{\"message\":{\"role\":\"assistant\",\"content\":\"Hel\"},\"done\":false}",
            decodeChatRecord "{\"message\":{\"role\":\"assistant\",\"content\":\"lo!\"},\"done\":true,\"eval_count\":2}") of
        (Right (Progress part), Right (Terminal final)) -> do
          chatRole part `shouldBe` Assistant
          chatContent part <> chatContent (finalMessage final) `shouldBe` "Hello!"
          evalCount (chatMetrics final) `shouldBe` Just 2
        _ -> expectationFailure "expected chat progress and completion"

    it "distinguishes a Chat message from its optional text" $ do
      model <- fixtureModel
      let input = chatInput model [userMessage "prompt"] defaultChatOptions
          native = prepareNativeChat defaultInferenceControls Nothing input
          message members = "{\"done\":true,\"message\":{\"role\":\"assistant\"" <> members <> "}}"
          calls = ",\"tool_calls\":[{\"function\":{\"name\":\"lookup\",\"arguments\":{}}}]"
          result final = let part = finalMessage final
                         in (chatRole part, chatContent part, map toolCallName (chatToolCalls part))
      configured <- right (singleResponse (prepareChat ConfiguredServer input) 200)
      cloud <- right (singleResponse (prepareChat OllamaCloud input) 200)
      enriched <- right (singleResponse native 200)
      forM_ [ fmap result . interpretBody configured
            , fmap result . interpretBody cloud
            , fmap (result . inferenceReplyValue) . interpretBody enriched
            ] $ \decode -> do
        forM_ [ (",\"content\":\"hello\"", "hello", [])
              , (",\"content\":\"\"", "", [])
              , ("", "", [])
              , (",\"content\":\"\"" <> calls, "", ["lookup"])
              , (calls, "", ["lookup"])
              ] $ \(members, content, names) ->
          decode (message members) `shouldBe` Right (Assistant, content, names)
        forM_ ["{\"done\":true}", "{\"done\":true,\"message\":null}", message ",\"content\":null"
              , message (",\"content\":null" <> calls)] $ \bytes ->
          decode bytes `shouldSatisfy` malformed

    it "retains message-less Chat residency and stream completion" $ do
      model <- fixtureModel
      let unload = defaultInferenceOptions {inferenceKeepAlive = Just UnloadImmediately}
      forM_ [(defaultInferenceOptions, "load"), (unload, "unload")] $ \(options, reason) -> do
        let input = chatInput model [] defaultChatOptions {chatInferenceOptions = options}
            record members = "{\"done\":true,\"done_reason\":\"" <> reason <> "\"" <> members <> "}"
        body <- right (singleResponse (prepareChat ConfiguredServer input) 200)
        forM_ ["", ",\"message\":{\"role\":\"assistant\",\"content\":\"\"}"] $ \members ->
          (chatContent . finalMessage <$> interpretBody body (record members)) `shouldBe` Right ""
        (() <$ interpretBody body (record ",\"message\":null")) `shouldSatisfy` malformed
      let input = chatInput model [userMessage "prompt"] defaultChatOptions
      stream <- right (streamResponse (prepareChatStream ConfiguredServer input) 200)
      case (stream "{\"done\":false,\"message\":{\"role\":\"assistant\",\"content\":\"hello\"}}",
            stream "{\"done\":true,\"eval_count\":2}") of
        (Right (Progress part), Right (Terminal final)) -> do
          chatContent part <> chatContent (finalMessage final) `shouldBe` "hello"
          evalCount (chatMetrics final) `shouldBe` Just 2
        _ -> expectationFailure "expected Chat progress and a message-less terminal record"
      forM_ ["{\"done\":false}", "{\"done\":true,\"message\":null}"] $ \bytes ->
        (() <$ stream bytes) `shouldSatisfy` malformed

    it "validates present Chat metadata in ordinary and native single and stream records" $ do
      model <- fixtureModel
      let input = chatInput model [userMessage "prompt"] defaultChatOptions
          controls = defaultInferenceControls
          record done content fields = "{\"message\":{\"role\":\"assistant\",\"content\":\""
            <> content <> "\"},\"done\":" <> done <> fields <> "}"
          progress = record "false" "part"
          terminal = record "true" "end"
          metadata = ",\"created_at\":\"2026-01-02T03:04:05.123456789-07:00\","
            <> "\"eval_count\":3,\"prompt_eval_cached_count\":0,\"total_duration\":17"
          expected = Metrics Nothing (Just "2026-01-02T03:04:05.123456789-07:00")
            Nothing (Just 17) Nothing Nothing (Just 0) Nothing (Just 3) Nothing
          absent = Metrics Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing
          projectFinal final = (chatContent (finalMessage final), chatMetrics final)
          projectRecord (Progress part) = Progress (chatContent part)
          projectRecord (Terminal final) = Terminal (projectFinal final)
          projectNative (Progress part) = Progress (chatContent (inferenceReplyValue part))
          projectNative (Terminal final) = Terminal (projectFinal (inferenceReplyValue final))
      ordinaryBody <- right (singleResponse (prepareChat ConfiguredServer input) 200)
      nativeBody <- right (singleResponse (prepareNativeChat controls Nothing input) 200)
      ordinaryStream <- right (streamResponse (prepareChatStream ConfiguredServer input) 200)
      nativeStream <- right (streamResponse (prepareNativeChatStream controls Nothing input) 200)
      forM_ [fmap projectFinal . interpretBody ordinaryBody,
             fmap (projectFinal . inferenceReplyValue) . interpretBody nativeBody] $ \decode -> do
        decode (terminal metadata) `shouldBe` Right ("end", expected)
        decode (terminal "") `shouldBe` Right ("end", absent)
        decode (progress metadata) `shouldBe` Left IncompleteSingle
        decode "{\"error\":\"stopped\",\"extension\":1}" `shouldBe` Left (ProviderError "stopped")
      forM_ [fmap projectRecord . ordinaryStream, fmap projectNative . nativeStream] $ \decode -> do
        decode (progress metadata) `shouldBe` Right (Progress "part")
        decode (progress "") `shouldBe` Right (Progress "part")
        decode (terminal metadata) `shouldBe` Right (Terminal ("end", expected))
        decode (terminal "") `shouldBe` Right (Terminal ("end", absent))
        decode "{\"error\":\"stopped\",\"extension\":1}" `shouldBe` Left (ProviderError "stopped")
      let invalid = [",\"created_at\":\"yesterday\"", ",\"created_at\":\"2026-01-02T03:04:05+24:00\"",
                     ",\"created_at\":42", ",\"done_reason\":false"]
            <> ["," <> key <> ":" <> value
               | key <- ["\"total_duration\"", "\"load_duration\"", "\"prompt_eval_count\"",
                         "\"prompt_eval_cached_count\"", "\"prompt_eval_duration\"", "\"eval_count\"", "\"eval_duration\""]
               , value <- ["-1", "\"bad\"", "0.5", "9223372036854775808", "null"]]
          decoders = [fmap (const ()) . interpretBody ordinaryBody, fmap (const ()) . interpretBody nativeBody,
                      fmap (const ()) . ordinaryStream, fmap (const ()) . nativeStream]
      forM_ decoders $ \decode -> do
        forM_ invalid $ \bad -> do
          decode (progress bad) `shouldSatisfy` malformed
          decode (terminal bad) `shouldSatisfy` malformed
        decode "{\"error\":\"stopped\",\"eval_count\":null}" `shouldSatisfy` malformed

    it "encodes options, image inputs, thinking choices and ordered tool history" $ do
      model <- fixtureModel
      level <- just (nonEmptyText "high")
      name <- just (nonEmptyText "lookup")
      schema <- right (validateObject "{ \"type\":\"object\" }")
      params <- right (validateObject "{\"type\":\"object\",\"properties\":{}}")
      arguments <- right (validateObject "{\"z\":-0.0, \"a\":2}")
      let user = (userMessage "image") {messageImages = ["\NUL"]}
          assistant = Message Assistant "" (Just "reason") [] [ToolCall (Just "call-1") (Just 0) "lookup" arguments] Nothing
          tool = Message Tool "result" Nothing [] [] (Just (ToolResultRef (Just "lookup") (Just "call-1")))
          options = InferenceOptions (Just (ThinkAt level)) (Just (SchemaFormat schema)) (Just UnloadImmediately)
            (Just params) (Just (Logprobs (Just 2)))
          chat = chatInput model [user, assistant, tool] (ChatOptions options [ToolDefinition name (Just "Find") params])
      snd (streamRequest (prepareChatStream ConfiguredServer chat)) `shouldBe` JSONBytes
        ("{\"model\":\"fixture\",\"messages\":[{\"role\":\"user\",\"content\":\"image\",\"images\":[\"AA==\"]},"
          <> "{\"role\":\"assistant\",\"content\":\"\",\"thinking\":\"reason\",\"tool_calls\":[{\"id\":\"call-1\","
          <> "\"function\":{\"index\":0,\"name\":\"lookup\",\"arguments\":{\"z\":-0.0, \"a\":2}}}]},"
          <> "{\"role\":\"tool\",\"content\":\"result\",\"tool_name\":\"lookup\",\"tool_call_id\":\"call-1\"}],"
          <> "\"stream\":true,\"think\":\"high\",\"format\":{ \"type\":\"object\" },\"keep_alive\":0,"
          <> "\"options\":{\"type\":\"object\",\"properties\":{}},\"logprobs\":true,\"top_logprobs\":2,"
          <> "\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"lookup\",\"description\":\"Find\","
          <> "\"parameters\":{\"type\":\"object\",\"properties\":{}}}}]}")
      let generate thinking = prepareGenerate ConfiguredServer $ generateInput model "p" "unused" $
            GenerateOptions (defaultInferenceOptions {inferenceThinking = Just thinking})
              (Just "suffix") (Just True) ["\SOH"]
          genPrefix = "{\"model\":\"fixture\",\"prompt\":\"p\",\"suffix\":\"suffix\",\"images\":[\"AQ==\"],\"think\":"
          genSuffix = ",\"stream\":false,\"raw\":true}"
      snd (singleRequest (generate UseModelDefault)) `shouldBe` JSONBytes (genPrefix <> "null" <> genSuffix)
      snd (singleRequest (generate (ThinkEnabled False))) `shouldBe` JSONBytes (genPrefix <> "false" <> genSuffix)
      nonEmptyText "" `shouldBe` Nothing

    it "preserves terminal tool calls, arguments, thinking, logprobs and metrics" $ do
      model <- fixtureModel
      let defaulted = defaultInferenceOptions {inferenceLogprobs = Just (Logprobs (Just 1))}
          input = chatInput model [] (ChatOptions defaulted [])
          response = "{\"message\":{\"role\":\"assistant\",\"content\":\"end\",\"thinking\":\"why\","
            <> "\"tool_calls\":[{\"id\":\"call-1\",\"function\":{\"index\":4,\"name\":\"lookup\","
            <> "\"argu\\u006dents\":{ \"z\":-0.00E+01, \"a\":{\"n\":1} }}}]},\"done\":true,\"done_reason\":\"stop\","
            <> "\"prompt_eval_cached_count\":3,\"logprobs\":[{\"token\":\"end\",\"logprob\":-0.25,"
            <> "\"bytes\":[101,110,100],\"top_logprobs\":[{\"token\":\"else\",\"logprob\":-1}]}]}"
      decode <- right (streamResponse (prepareChatStream ConfiguredServer input) 200)
      event <- right (decode response)
      case event of
        Progress _ -> expectationFailure "expected terminal chat"
        Terminal final -> do
          let part = finalMessage final
          (chatContent part, chatThinking part) `shouldBe` ("end", Just "why")
          (doneReason (chatMetrics final), promptEvalCachedCount (chatMetrics final)) `shouldBe` (Just "stop", Just 3)
          chatLogprobs part `shouldBe` [Logprob (TokenProbability "end" (-0.25) (Just [101,110,100]))
            [TokenProbability "else" (-1) Nothing]]
          case chatToolCalls part of
            [call] -> do
              (toolCallId call, toolCallIndex call, toolCallName call) `shouldBe` (Just "call-1", Just 4, "lookup")
              let history = Message Assistant "" Nothing [] [call] Nothing
              snd (singleRequest (prepareChat ConfiguredServer (chatInput model [history] defaultChatOptions)))
                `shouldBe` JSONBytes
                  ("{\"model\":\"fixture\",\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":["
                   <> "{\"id\":\"call-1\",\"function\":{\"index\":4,\"name\":\"lookup\","
                   <> "\"arguments\":{ \"z\":-0.00E+01, \"a\":{\"n\":1} }}}]}],\"stream\":false}")
            _ -> expectationFailure "expected one decoded call"

      let genInput = generateInput model "p" "" (defaultGenerateOptions {generateInferenceOptions = defaulted})
      genBody <- right (singleResponse (prepareGenerate ConfiguredServer genInput) 200)
      genFinal <- right (interpretBody genBody $ "{\"response\":\"\",\"thinking\":\"plan\",\"done\":true,"
        <> "\"tool_calls\":[{\"function\":{\"name\":\"lookup\",\"arguments\":{}}}],"
        <> "\"logprobs\":[{\"token\":\"token\",\"logprob\":0}]}")
      generateThinking (finalOutput genFinal) `shouldBe` Just "plan"
      map toolCallName (generateToolCalls (finalOutput genFinal)) `shouldBe` ["lookup"]
      map (tokenText . generatedToken) (generateLogprobs (finalOutput genFinal)) `shouldBe` ["token"]

    it "keeps distinct tool calls paired with their original arguments and diagnostics" $ do
      model <- fixtureModel
      let chat = chatInput model [] defaultChatOptions
          generate = generateInput model "prompt" "" defaultGenerateOptions
          firstArgs = "{ \"z\":-0.00E+01, \"a\":2 }"
          secondArgs = "{\"a\":1e-2,\"z\":[0,-0]}"
          calls = "[{\"id\":\"first\",\"funct\\u0069on\":{\"index\":5,\"name\":\"read\","
            <> "\"argu\\u006dents\":" <> firstArgs <> "}},"
            <> "{\"function\":{\"arguments\":" <> secondArgs <> ",\"name\":\"write\",\"index\":1}},"
            <> "{\"id\":\"third\",\"function\":{\"index\":3,\"name\":\"list\",\"arguments\":{}}}]"
          chatReply items = "{\"mess\\u0061ge\":{\"role\":\"assistant\",\"tool_\\u0063alls\":" <> items <> "},\"done\":true}"
          generateReply items = "{\"done\":true,\"response\":\"\",\"tool_\\u0063alls\":" <> items <> "}"
      chatBody <- right (singleResponse (prepareChat ConfiguredServer chat) 200)
      generateBody <- right (singleResponse (prepareGenerate ConfiguredServer generate) 200)
      let decodeChatCalls = fmap (chatToolCalls . finalMessage) . interpretBody chatBody . chatReply
          decodeGenerateCalls = fmap (generateToolCalls . finalOutput) . interpretBody generateBody . generateReply
      forM_ [decodeChatCalls, decodeGenerateCalls] $ \decode -> do
        decoded <- right (decode calls)
        map (\call -> (toolCallId call, toolCallIndex call, toolCallName call)) decoded
          `shouldBe` [(Just "first", Just 5, "read"), (Nothing, Just 1, "write"), (Just "third", Just 3, "list")]
        let history = Message Assistant "" Nothing [] decoded Nothing
        snd (singleRequest (prepareChat ConfiguredServer (chatInput model [history] defaultChatOptions)))
          `shouldBe` JSONBytes
            ("{\"model\":\"fixture\",\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":["
              <> "{\"id\":\"first\",\"function\":{\"index\":5,\"name\":\"read\",\"arguments\":"
              <> LBS.fromStrict firstArgs <> "}},{\"function\":{\"index\":1,\"name\":\"write\",\"arguments\":"
              <> LBS.fromStrict secondArgs <> "}},{\"id\":\"third\",\"function\":{\"index\":3,\"name\":\"list\","
              <> "\"arguments\":{}}}]}],\"stream\":false}")
        fmap length (decode "[]") `shouldBe` Right 0
        forM_
          [ ("null", "Error in $: expected a tool call array")
          , ("[0,{}]", "Error in $: parsing tool call failed, expected Object, but encountered Number")
          , ("[{},0]", "Error in $: key \"function\" not found")
          , ("[{\"function\":{\"name\":\"read\"}}]", "Error in $: missing expected JSON member")
          , ("[{\"id\":\"third\",\"function\":{\"index\":3,\"name\":\"list\"}}]", "Error in $: missing expected JSON member")
          , ("[{\"function\":{\"name\":\"read\",\"arguments\":[]}}]", "Error in $: expected a JSON object")
          , ("[0,{\"function\":{},\"funct\\u0069on\":{}}]", "duplicate JSON key: \"function\"")
          , ("[{\"function\":{\"name\":\"read\",\"arguments\":{},\"argu\\u006dents\":{}}}]",
              "duplicate JSON key: \"arguments\"")
          ] $ \(wire, diagnostic) ->
            fmap length (decode wire) `shouldBe` Left (MalformedResponse diagnostic)

    it "distinguishes incomplete, missing, malformed, mixed and provider failures" $ do
      model <- fixtureModel
      body <- right (singleResponse (prepareGenerate ConfiguredServer (generateInput model "p" "" defaultGenerateOptions)) 200)
      let decode = fmap (const ()) . interpretBody body
      decode "{\"response\":\"Hel\",\"done\":false}" `shouldBe` Left IncompleteSingle
      decode "" `shouldBe` Left MissingBody
      decode " \r\t" `shouldSatisfy` malformed
      decode "{\"error\":\"model stopped\",\"unknown_metadata\":1}" `shouldBe` Left (ProviderError "model stopped")
      mapM_ (\bytes -> decode bytes `shouldSatisfy` malformed)
        [ "{\"error\":\"bad\",\"eval_count\":1}", "{\"error\":\"bad\",\"done\":true}", "{\"error\":1}"
        , "{\"response\":\"ok\"}", "{\"response\":1,\"done\":true}", "{\"done\":true,\"done\":false}"
        , "{\"done\":true,\"response\":\"\",\"tool_calls\":[{\"function\":{\"name\":\"f\",\"arguments\":[]}}]}"
        ]
      chatBody <- right (singleResponse (prepareChat ConfiguredServer (chatInput model [] defaultChatOptions)) 200)
      (chatContent . finalMessage <$> interpretBody chatBody "{\"done\":true}") `shouldBe` Right ""
      let optional = OptionalBody False (\bytes -> if bytes == "{}" then Right True else Left (MalformedResponse "fixture"))
      interpretBody optional "" `shouldBe` Right False
      interpretBody optional "{}" `shouldBe` Right True
      interpretBody optional " " `shouldSatisfy` malformed
