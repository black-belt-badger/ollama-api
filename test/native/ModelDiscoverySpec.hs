{-# LANGUAGE OverloadedStrings #-}

module ModelDiscoverySpec (spec) where

import Control.Monad (forM_)
import qualified Data.ByteString.Lazy as LBS
import qualified Data.Text.Encoding as Text (encodeUtf8)
import DiscoveryChecks (discoveryChecks)
import NativeTestSupport (checkGet, checkJSON, checkOnly200, fixtureModel, just, malformed, right)
import qualified Ollama.Models as Models
import Ollama.Native.Contracts
import Ollama.Native.Operations
import Ollama.Reply (WireTime (..), fixedMember, utcTime)
import Test.Hspec

spec :: Spec
spec = do
  describe "native model discovery fields" $ do
    it "projects catalogue capabilities and correlates running rows with their runners" $ do
      let tags = prepareNativeTags ConfiguredServer
          rawTags = "{\"models\":[{\"name\":\"fixture\",\"capabilities\":[\"completion\",\"vision\"],"
            <> "\"details\":{\"runner\":\"mlx\",\"context_length\":8192,\"embedding_length\":256}}]}"
          rawPS = "{\"models\":[{\"model\":\"fixture\",\"runner\":\"mlx\",\"context_length\":8192},"
            <> "{\"model\":\"fixture\",\"runner\":\"llamacpp\",\"context_length\":4096}]}"
      singleRequest tags `shouldBe` singleRequest (prepareTags ConfiguredServer)
      singleRequest prepareNativePS `shouldBe` singleRequest preparePS
      tagsBody <- right (singleResponse tags 200)
      psBody <- right (singleResponse prepareNativePS 200)
      tagsReply <- right (interpretBody tagsBody rawTags)
      psReply <- right (interpretBody psBody rawPS)
      replyBytes tagsReply `shouldBe` rawTags
      replyBytes psReply `shouldBe` rawPS
      map (\entry -> (availableName (nativeTagModel entry), nativeTagCapabilities entry,
             showDetailsRunner <$> nativeTagDetails entry, showEmbeddingLength <$> nativeTagDetails entry))
          (replyValue tagsReply)
        `shouldBe` [(Just "fixture", Just ["completion", "vision"], Just (Just "mlx"), Just (Just 256))]
      map (\entry -> (runningModel (nativeRunningModel entry), nativeRunningRunner entry,
             runningContext (nativeRunningModel entry))) (replyValue psReply)
        `shouldBe` [(Just "fixture", Just "mlx", Just 8192), (Just "fixture", Just "llamacpp", Just 4096)]
      interpretBody tagsBody "{\"models\":[{\"capabilities\":[\"vision\",null]}]}" `shouldSatisfy` malformed
      interpretBody psBody "{\"models\":[{\"runner\":true}]}" `shouldSatisfy` malformed

  describe "prepared model discovery" $ do
    it "binds bodyless GETs to the catalog, process and version results" $ do
      let localTags = prepareTags ConfiguredServer
          cloudTags = prepareTags OllamaCloud
      checkGet (singleRequest localTags) ConfiguredServer ConfiguredByExecutor "/api/tags" ""
      checkGet (singleRequest cloudTags) OllamaCloud PublicCloudCatalog "/api/tags" ""
      checkGet (singleRequest preparePS) ConfiguredServer ConfiguredByExecutor "/api/ps" ""
      checkGet (singleRequest prepareVersion) ConfiguredServer ConfiguredByExecutor "/api/version" ""
      checkOnly200 localTags
      checkOnly200 cloudTags
      checkOnly200 prepareVersion
      localTagsBody <- right (singleResponse localTags 200)
      tags <- right (singleResponse cloudTags 200)
      ps <- right (singleResponse preparePS 200)
      version <- right (singleResponse prepareVersion 200)
      let catalog = " { \"models\":[{\"name\":\"fixture\",\"remote_host\":\"https://example.com\"}]} "
      result <- right (interpretBody tags catalog)
      map availableName (replyValue result) `shouldBe` [Just "fixture"]
      replyBytes result `shouldBe` catalog
      interpretBody localTagsBody catalog `shouldBe` Right result
      forM_ [localTagsBody, tags] $ \tagsBody -> do
        interpretBody tagsBody "" `shouldBe` Left MissingBody
        interpretBody tagsBody "{}" `shouldSatisfy` malformed
      fmap (map runningContext . replyValue)
        (interpretBody ps "{\"models\":[{\"name\":\"fixture\",\"context_length\":2048}]}")
        `shouldBe` Right [Just 2048]
      fmap replyValue (interpretBody version "{\"version\":\"0.1.2\"}")
        `shouldBe` Right (ServerVersion "0.1.2")
      interpretBody version "" `shouldBe` Left MissingBody
      interpretBody version "{\"version\":1}" `shouldSatisfy` malformed

    it "rejects mixed Tags success and error replies while preserving unknown extensions" $ do
      forM_ [prepareTags ConfiguredServer, prepareTags OllamaCloud] $ \operation -> do
        body <- right (singleResponse operation 200)
        let raw = "{\"models\":[],\"future\":true}"
        fmap replyBytes (interpretBody body raw) `shouldBe` Right raw
        interpretBody body "{\"error\":\"denied\",\"future\":true}" `shouldBe` Left (ProviderError "denied")
        interpretBody body "{\"error\":\"denied\",\"models\":[]}" `shouldSatisfy` malformed
      native <- right (singleResponse (prepareNativeTags ConfiguredServer) 200)
      discovery <- right (singleResponse (prepareTagsDiscovery OllamaCloud) 200)
      interpretBody native "{\"models\":[],\"error\":\"denied\"}" `shouldSatisfy` malformed
      interpretBody discovery "{\"models\":[],\"error\":\"denied\"}" `shouldSatisfy` malformed

    it "rejects out-of-range process expiry offsets and keeps non-UTC spelling" $ do
      body <- right (singleResponse preparePS 200)
      native <- right (singleResponse prepareNativePS 200)
      let replyAt time = "{\"models\":[{\"expires_at\":\"" <> time <> "\"}]}"
          normal = "2026-01-02T03:04:05.125Z"
          getExpiry reply = case replyValue reply of
            [row] -> just (runningExpiry row)
            other -> fail ("expected process row, got " <> show other)
      base <- right (interpretBody body (replyAt normal)) >>= getExpiry
      forM_ [("2026-01-02T05:04:05.125+02", "2026-01-02T05:04:05.125+02"),
             ("2026-01-02T04:34:05.125+01:30", "2026-01-02T04:34:05.125+01:30"),
             ("2026-01-01T22:04:05.125-05:00", "2026-01-01T22:04:05.125-05:00")] $ \(wire, spelling) -> do
        let expected = WireTime spelling (utcTime base)
        right (interpretBody body (replyAt wire)) >>= (\reply -> getExpiry reply `shouldReturn` expected)
        fmap (map (runningExpiry . nativeRunningModel) . replyValue) (interpretBody native (replyAt wire))
          `shouldBe` Right [Just expected]
        direct <- right (Models.decodeRunning (replyAt wire)) >>= right
        getExpiry direct `shouldReturn` expected
      let valid = replyAt "2017-01-01T00:59:60+01"
      _ <- right (Models.decodeRunning valid) >>= right
      _ <- right (interpretBody body valid)
      _ <- right (interpretBody native valid)
      forM_ ["2024-01-30T12:34:60Z", "2017-01-01T00:59:60+02"] $ \stamp -> do
        let raw = replyAt stamp
        Models.decodeRunning raw `shouldSatisfy` either (const True) (const False)
        interpretBody body raw `shouldSatisfy` malformed
        interpretBody native raw `shouldSatisfy` malformed
      forM_ ["+01:99", "+24:00"] $ \zone -> do
        let raw = replyAt ("2026-01-02T03:04:05" <> zone)
        interpretBody body raw `shouldSatisfy` malformed
        interpretBody native raw `shouldSatisfy` malformed

    it "keeps blank and aliased Show selectors and the default-manifest response" $ do
      model <- fixtureModel
      forM_ [("", ""), (" \t ", " \\t "), (" llama.cpp ", " llama.cpp ")] $ \(runner, wire) -> do
        let operation = prepareShow ((defaultShowInput model False) {showSelection = SelectRunner runner})
        checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/api/show"
          (JSONBytes ("{\"model\":\"fixture\",\"verbose\":false,\"runner\":\"" <> wire <> "\"}"))
        body <- right (singleResponse operation 200)
        result <- right (interpretBody body "{\"details\":{\"runner\":\"llamacpp\"}}")
        case replyValue result of
          ShowModel info -> (showDetails info >>= showDetailsRunner) `shouldBe` Just "llamacpp"
          other -> expectationFailure ("expected ordinary model description, got " <> show other)

    it "reads Show's stored system prompt after an explicitly empty override" $ do
      model <- fixtureModel
      let operation = prepareShow ((defaultShowInput model False) {showSystemOverride = Just ""})
      snd (singleRequest operation) `shouldBe` JSONBytes "{\"model\":\"fixture\",\"verbose\":false,\"system\":\"\"}"
      body <- right (singleResponse operation 200)
      result <- right (interpretBody body "{\"system\":\"stored system\"}")
      case replyValue result of
        ShowModel info -> showSystem info `shouldBe` Just "stored system"
        other -> expectationFailure ("expected ordinary model description, got " <> show other)

    it "keeps pre-override Show parameters and post-override Modelfile independently" $ do
      model <- fixtureModel
      options <- right (validateObject "{\"num_ctx\":4096}")
      let operation = prepareShow ((defaultShowInput model False) {showOptions = Just options})
      snd (singleRequest operation) `shouldBe` JSONBytes "{\"model\":\"fixture\",\"verbose\":false,\"options\":{\"num_ctx\":4096}}"
      body <- right (singleResponse operation 200)
      result <- right (interpretBody body "{\"parameters\":\"num_ctx 2048\",\"modelfile\":\"FROM fixture\\nPARAMETER num_ctx 4096\"}")
      case replyValue result of
        ShowModel info -> do
          showParameters info `shouldBe` Just "num_ctx 2048"
          showModelfile info `shouldBe` Just "FROM fixture\nPARAMETER num_ctx 4096"
        other -> expectationFailure ("expected ordinary model description, got " <> show other)

    it "retains independently valid Show thinking fields even if they contradict each other" $ do
      model <- fixtureModel
      body <- right (singleResponse (prepareShowDiscovery (defaultShowInput model False)) 200)
      let raw = "{\"thinking\":{\"values\":[\"low\"],\"default\":\"high\"}}"
      reply <- right (interpretBody body raw)
      replyBytes reply `shouldBe` raw
      case replyValue reply of
        ShowDiscoveryModel description ->
          showDiscoveryThinking description `shouldBe` DiscoveryPresent
            (DiscoveryThinking (DiscoveryPresent [ThinkingLevel "low"]) (DiscoveryPresent (ThinkingLevel "high")))
        other -> expectationFailure ("expected discovery model, got " <> show other)

    it "selects a runner and reads the model description with manifest summaries" $ do
      model <- fixtureModel
      options <- right (validateObject "{ \"num_ctx\":-0.00E+02 }")
      let base = defaultShowInput model False
          selected = prepareShow (base {showSelection = SelectRunner "mlx", showVerbose = True,
            showSystemOverride = Just "override", showOptions = Just options})
      checkJSON (singleRequest (prepareShow base)) ConfiguredServer ConfiguredByExecutor "/api/show"
        (JSONBytes "{\"model\":\"fixture\",\"verbose\":false}")
      checkJSON (singleRequest selected) ConfiguredServer ConfiguredByExecutor "/api/show"
        (JSONBytes ("{\"model\":\"fixture\",\"verbose\":true,\"runner\":\"mlx\",\"system\":\"override\","
          <> "\"options\":{ \"num_ctx\":-0.00E+02 }}"))
      showBody <- right (singleResponse selected 200)
      let raw = "{\"modelfile\":\"FROM fixture\",\"system\":\"override\",\"remote_model\":\"original\","
            <> "\"remote_host\":\"https://example.com\",\"details\":{\"runner\":\"mlx\",\"context_length\":4096,"
            <> "\"embedding_length\":128},\"projector_info\":{\"width\":21},\"messages\":[{\"role\":\"user\","
            <> "\"content\":\"hello\"}],\"voices\":[\"voice\"],\"manifests\":[{\"runner\":\"mlx\","
            <> "\"digest\":\"sha256:fixture\",\"format\":\"safetensors\",\"selected\":true}],"
            <> "\"requires\":\"0.99\",\"model_info\":null,\"unexpected\":-0.0}"
      result <- right (interpretBody showBody raw)
      info <- case replyValue result of
        ShowModel description -> pure description
        other -> fail ("expected model description, got " <> show other)
      (showModelfile info, showSystem info, showRemoteModel info, showRemoteHost info)
        `shouldBe` (Just "FROM fixture", Just "override", Just "original", Just "https://example.com")
      (showDetailsRunner <$> showDetails info, showContextLength <$> showDetails info, showEmbeddingLength <$> showDetails info)
        `shouldBe` (Just (Just "mlx"), Just (Just 4096), Just (Just 128))
      (length <$> showMessages info, showVoices info, showRequires info)
        `shouldBe` (Just 1, Just ["voice"], Just "0.99")
      showManifests info `shouldBe`
        Just [ShowManifest (Just "sha256:fixture") (Just "mlx") (Just "safetensors") (Just True)]
      showProjectorInfo info `shouldSatisfy` (/= Nothing)
      showModelInfo info `shouldBe` Nothing
      replyBytes result `shouldBe` raw
      interpretBody showBody "{\"manifests\":[{\"selected\":\"yes\"}]}" `shouldSatisfy` malformed

    it "decodes full all-manifests child descriptions and their nested summaries" $ do
      model <- fixtureModel
      let operation = prepareShow ((defaultShowInput model False) {showSelection = AllManifests})
          raw = "{\"license\":\"combined license\",\"manifests\":[{\"runner\":\"mlx\","
            <> "\"modelfile\":\"FROM fixture\",\"model_info\":{\"general.architecture\":\"fixture\"},"
            <> "\"details\":{\"runner\":\"mlx\",\"context_length\":4096},\"capabilities\":[\"completion\"],"
            <> "\"manifests\":[{\"runner\":\"mlx\",\"selected\":true},{\"runner\":\"ggml\"}]},"
            <> "{\"runner\":\"ggml\",\"modelfile\":\"FROM other\",\"model_info\":null}]}"
      checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/api/show"
        (JSONBytes "{\"model\":\"fixture\",\"verbose\":false,\"all_manifests\":true}")
      showBody <- right (singleResponse operation 200)
      result <- right (interpretBody showBody raw)
      case replyValue result of
        ShowAllManifests (ShowManifestsResult license [first, second]) -> do
          license `shouldBe` Just "combined license"
          map showChildRunner [first, second] `shouldBe` [Just "mlx", Just "ggml"]
          map (showModelfile . showChildDescription) [first, second]
            `shouldBe` [Just "FROM fixture", Just "FROM other"]
          let description = showChildDescription first
          showModelInfo description `shouldSatisfy` maybe False (not . null)
          showModelInfo (showChildDescription second) `shouldBe` Nothing
          (showDetails description >>= showContextLength) `shouldBe` Just 4096
          (showDetails description >>= showDetailsRunner) `shouldBe` Just "mlx"
          showCapabilities description `shouldBe` Just ["completion"]
          showManifests description `shouldBe` Just
            [ShowManifest Nothing (Just "mlx") Nothing (Just True), ShowManifest Nothing (Just "ggml") Nothing Nothing]
        other -> expectationFailure ("expected two manifest descriptions, got " <> show other)
      replyBytes result `shouldBe` raw
      let childFields = fixedMember (replyFields result) "manifests"
      (childFields >>= (`fixedMember` "modelfile")) `shouldSatisfy` (/= Nothing)
      (childFields >>= (`fixedMember` "manifests") >>= (`fixedMember` "selected")) `shouldSatisfy` (/= Nothing)
      fmap replyValue (interpretBody showBody "{\"manifests\":[]}")
        `shouldBe` Right (ShowAllManifests (ShowManifestsResult Nothing []))
      interpretBody showBody "{\"model_info\":{}}" `shouldSatisfy` malformed
      interpretBody showBody "{\"manifests\":[{\"details\":{\"context_length\":-1}}]}" `shouldSatisfy` malformed
      interpretBody showBody "{\"error\":\"denied\",\"manifests\":null}" `shouldBe` Left (ProviderError "denied")

    it "keeps the ordinary response for proxied cloud references" $ do
      forM_ [ "fixture:cloud", "fixture:8b-cloud", " fixture: CLOUD "
            , "fixture:cloud\x0085", "fixture:cloud\x2028", "fixture:cloud\x2029"
            ] $ \reference -> do
        model <- just (mkModel reference)
        let operation = prepareShow ((defaultShowInput model False) {showSelection = AllManifests})
        checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/api/show" $ JSONBytes
          ("{\"model\":\"" <> LBS.fromStrict (Text.encodeUtf8 reference)
            <> "\",\"verbose\":false,\"all_manifests\":true}")
        showBody <- right (singleResponse operation 200)
        result <- right (interpretBody showBody "{\"modelfile\":\"FROM fixture\",\"model_info\":{}}")
        case replyValue result of
          ShowModel description -> showModelfile description `shouldBe` Just "FROM fixture"
          other -> expectationFailure ("expected cloud model description, got " <> show other)

    it "retains a Cloud Show runner on the wire and accepts the proxied ordinary description" $ do
      model <- just (mkModel "fixture:cloud")
      let operation = prepareShow ((defaultShowInput model False) {showSelection = SelectRunner " llama.cpp "})
      snd (singleRequest operation) `shouldBe` JSONBytes
        "{\"model\":\"fixture:cloud\",\"verbose\":false,\"runner\":\" llama.cpp \"}"
      body <- right (singleResponse operation 200)
      result <- right (interpretBody body "{\"modelfile\":\"FROM fixture\"}")
      case replyValue result of
        ShowModel info -> (showModelfile info, showDetails info >>= showDetailsRunner) `shouldBe` (Just "FROM fixture", Nothing)
        other -> expectationFailure ("expected ordinary Cloud description, got " <> show other)

  describe "opt-in prepared model discovery" $
    mapM_ (uncurry it) discoveryChecks
