{-# LANGUAGE OverloadedStrings #-}

module LifecycleSpec (spec) where

import Control.Monad (forM_)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as Char8
import qualified Data.ByteString.Lazy as LBS
import NativeTestSupport (checkJSON, fixtureModel, just, malformed, right)
import Ollama.Native.Contracts
import Ollama.Native.Framing (positiveByteCount)
import Ollama.Native.Operations
import StreamChecks
import Test.Hspec

spec :: Spec
spec = do
  describe "native lifecycle error records" $ do
    it "selects an HTTP Create failure before progress and reads an error record after progress" $ do
      model <- fixtureModel
      invalid <- right (parseCreateConfig "{\"list\":[\"\"]}")
      config <- right (parseCreateConfig "{\"list\":[\"fixture-mlx\"]}")
      safetensors <- right (parseCreateConfig ("{\"files\":{\"model.safetensors\":\"sha256:" <> BS.replicate 64 97 <> "\"}}"))
      let beforeProgress = "{\"error\":\"manifest list contains an empty model\"}"
          afterProgress = "{\"error\":\"manifest list entry fixture-mlx is already a manifest list\"}"
      (const () <$> streamResponse (prepareCreateStream model invalid) 400) `shouldBe` Left (UnexpectedStatus 400)
      (const () <$> singleResponse (prepareCreate model invalid) 400) `shouldBe` Left (UnexpectedStatus 400)
      (const () <$> streamResponse (prepareCreateStream model safetensors) 503) `shouldBe` Left (UnexpectedStatus 503)
      decodeNativeError beforeProgress `shouldBe` Right (NativeError "manifest list contains an empty model" Nothing Nothing Nothing)
      decode <- right (streamResponse (prepareCreateStream model config) 200)
      limit <- just (positiveByteCount 128)
      interpretStream limit decode (progressStatus . replyValue) (const (Completed "success" Nothing)) False
        ["{\"status\":\"reading manifest fixture-mlx\"}\n" <> afterProgress <> "\n"]
        `shouldBe` (["reading manifest fixture-mlx"],
          Left (ProtocolFailure (ProviderError "manifest list entry fixture-mlx is already a manifest list")))
      decodeNativeError afterProgress
        `shouldBe` Right (NativeError "manifest list entry fixture-mlx is already a manifest list" Nothing Nothing Nothing)

    it "selects HTTP 500 for early Pull and Push failures and reads an error record after progress" $ do
      model <- fixtureModel
      let operations = [preparePullStream (PullInput model Nothing False), preparePushStream (PushInput model False)]
          failure = "{\"error\":\"registry unavailable\"}"
      limit <- just (positiveByteCount 128)
      forM_ operations $ \operation -> do
        (const () <$> streamResponse operation 500) `shouldBe` Left (UnexpectedStatus 500)
        decode <- right (streamResponse operation 200)
        interpretStream limit decode (progressStatus . replyValue) (const (Completed "success" Nothing)) False
          ["{\"status\":\"transferring manifest\"}\n" <> failure <> "\n"]
          `shouldBe` (["transferring manifest"], Left (ProtocolFailure (ProviderError "registry unavailable")))

  describe "prepared blobs" $
    it "binds the canonical path, status and empty-body rule without an upload source" $ do
      digest <- right (parseBlobDigest "sha256:BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD")
      let headOp = prepareBlobHead digest
          upload = prepareBlobUpload digest
          (headRequest, body) = singleRequest headOp
          (uploadHead, uploadDigest) = uploadRequest upload
          path = "/api/blobs/sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
      (requestMethod headRequest, requestPath headRequest, requestQuery headRequest,
        requestDestination headRequest, requestContentType headRequest, body)
        `shouldBe` ("HEAD", path, "", ConfiguredServer, Nothing, NoBody)
      (requestMethod uploadHead, requestPath uploadHead, requestQuery uploadHead,
        requestDestination uploadHead, requestContentType uploadHead, uploadDigest)
        `shouldBe` ("POST", path, "", ConfiguredServer, Just "application/octet-stream", digest)
      present <- right (singleResponse headOp 200)
      absent <- right (singleResponse headOp 404)
      existing <- right (uploadResponse upload 200)
      created <- right (uploadResponse upload 201)
      interpretBody present "" `shouldBe` Right BlobPresent
      interpretBody absent "" `shouldBe` Right BlobAbsent
      interpretBody absent "{}" `shouldBe` Left UnexpectedBody
      interpretBody existing "" `shouldBe` Right BlobExisting
      interpretBody created "" `shouldBe` Right BlobCreated
      interpretBody created "{}" `shouldBe` Left UnexpectedBody
      interpretBody created " \r\n" `shouldBe` Left UnexpectedBody
      (const () <$> uploadResponse upload 404) `shouldBe` Left (UnexpectedStatus 404)

  describe "prepared lifecycle" $ do
    it "writes matching stream bits and keeps checked creation fragments" $ do
      model <- fixtureModel
      runner <- just (nonEmptyText "mlx")
      config <- right (parseCreateConfig "{\"parameters\":{ \"temperature\":-0.00e+2 },\"quantize\":\"q4\"}")
      parseCreateConfig "{\"adapters\":{}}" `shouldSatisfy` either (const True) (const False)
      let pull = PullInput model (Just runner) False
          push = PushInput model True
          createSuffix = ",\"parameters\":{ \"temperature\":-0.00e+2 },\"quantize\":\"q4\"}"
          progress = "{\"status\":\"successfully downloading\",\"digest\":\"sha256:wire\",\"total\":3,\"completed\":2,\"done\":true}"
          success = " { \"status\":\"success\" } "
      forM_
        [ ("/api/create", "{\"model\":\"fixture\",\"stream\":", createSuffix,
            prepareCreate model config, prepareCreateStream model config)
        , ("/api/pull", "{\"model\":\"fixture\",\"runner\":\"mlx\",\"stream\":", "}", preparePull pull, preparePullStream pull)
        , ("/api/push", "{\"insecure\":true,\"model\":\"fixture\",\"stream\":", "}", preparePush push, preparePushStream push)
        ] $ \(path, prefix, suffix, single, stream) -> do
          checkJSON (singleRequest single) ConfiguredServer ConfiguredByExecutor path (JSONBytes (prefix <> "false" <> suffix))
          checkJSON (streamRequest stream) ConfiguredServer ConfiguredByExecutor path (JSONBytes (prefix <> "true" <> suffix))
          (const () <$> streamResponse stream 201) `shouldBe` Left (UnexpectedStatus 201)
          body <- right (singleResponse single 200)
          interpretBody body progress `shouldBe` Left IncompleteSingle
          interpretBody body "{\"status\":\"Success\"}" `shouldBe` Left IncompleteSingle
          fmap replyBytes (interpretBody body success) `shouldBe` Right success
          interpretBody body "{\"error\":\"denied\"}" `shouldBe` Left (ProviderError "denied")
          interpretBody body "{\"status\":\"success\",\"total\":-1}" `shouldSatisfy` malformed
          decode <- right (streamResponse stream 200)
          forM_ ["{\"status\":\"pulling\",\"total\":2,\"completed\":3}",
                 "{\"status\":\"success\",\"total\":2,\"completed\":3}"] $ \bad -> do
            interpretBody body bad `shouldSatisfy` malformed
            decode bad `shouldSatisfy` malformed
          -- Success is a status, with or without a final byte-count pair.
          forM_ ["", ",\"total\":3", ",\"completed\":2", ",\"total\":3,\"completed\":3",
                 ",\"total\":3,\"completed\":2"] $ \counters ->
            case decode ("{\"status\":\"success\"" <> counters <> "}") of
              Right (Terminal _) -> pure ()
              other -> expectationFailure ("expected terminal, got " <> show other)
          case decode progress of
            Right (Progress reply) -> do
              let details = replyValue reply
              (progressDigest details, progressTotal details, progressCompleted details)
                `shouldBe` (Just "sha256:wire", Just 3, Just 2)
            other -> expectationFailure ("expected progress, got " <> show other)
          case decode success of
            Right (Terminal reply) -> replyBytes reply `shouldBe` success
            other -> expectationFailure ("expected terminal, got " <> show other)
          case decode "{\"status\":\"Success\"}" of
            Right (Progress reply) -> progressStatus (replyValue reply) `shouldBe` "Success"
            other -> expectationFailure ("expected case-sensitive progress, got " <> show other)

    it "rejects case-folded collisions in Create struct fields in either key order" $ do
      model <- fixtureModel
      let config message = "{\"messages\":[{" <> message <> "}]}"
          call fields = config ("\"role\":\"assistant\",\"tool_calls\":[{" <> fields <> "}]")
          function fields = call ("\"function\":{" <> fields <> "}")
          check build prefix a b = forM_ [a <> "," <> b, b <> "," <> a] $ \fields ->
            parseCreateConfig (build (prefix <> fields))
              `shouldSatisfy` either (Char8.isInfixOf "case-insensitive creation field collision" . Char8.pack) (const False)
      check config "\"role\":\"user\"," "\"content\":\"a\"" "\"Content\":\"b\""
      check config "" "\"role\":\"user\"" "\"ROLE\":\"assistant\""
      check call "" "\"function\":{}" "\"Function\":{}"
      check call "" "\"id\":\"a\"" "\"ID\":\"b\""
      check function "" "\"index\":1" "\"INDEX\":2"
      check function "" "\"arguments\":{}" "\"Arguments\":{}"
      let raw = function "\"NAME\":\"lookup\",\"Arguments\":{\"X\":-0.00E+1,\"x\":2}"
      checked <- right (parseCreateConfig raw)
      checkJSON (singleRequest (prepareCreate model checked)) ConfiguredServer ConfiguredByExecutor "/api/create"
        (JSONBytes (LBS.fromStrict ("{\"model\":\"fixture\",\"stream\":false," <> BS.drop 1 raw)))

    it "requires draft files only for nonempty draft quantization values" $ do
      forM_ ["{\"draft_quantize\":\"q4\"}", "{\"draft_quantize\":\"q4\",\"draft_files\":{}}"] $ \raw ->
        parseCreateConfig raw `shouldSatisfy` either (== "Error in $: draft_quantize requires nonempty draft_files") (const False)
      _ <- right (parseCreateConfig "{\"draft_quantize\":\"\"}")
      _ <- right (parseCreateConfig ("{\"draft_quantize\":\"q4\",\"draft_files\":{\"weights/draft.gguf\":\"" <> fixtureDigest <> "\"}}"))
      pure ()

    it "accepts nested file names and bounds each Create file map independently" $ do
      forM_ ["files", "draft_files"] $ \field -> do
        let config pairs = "{\"" <> field <> "\":{" <> Char8.intercalate "," pairs <> "}}"
            entry name = "\"" <> name <> "\":\"" <> fixtureDigest <> "\""
            entries = [entry ("weights/" <> Char8.pack (show n) <> ".gguf") | n <- [1 :: Int .. 1025]]
        _ <- right (parseCreateConfig (config (take 1024 entries)))
        parseCreateConfig (config entries)
          `shouldSatisfy` either (Char8.isInfixOf "exceeds 1024 entries" . Char8.pack) (const False)
        forM_ ["", ".", "..", "../a.gguf", "/a.gguf", "dir//a.gguf", "dir/./a.gguf", "dir/../a.gguf",
               "dir/a.gguf/", "C:a.gguf", "dir\\\\a.gguf"] $ \name ->
          parseCreateConfig (config [entry name])
            `shouldSatisfy` either (Char8.isInfixOf "invalid creation file path" . Char8.pack) (const False)

    it "allows manifest lists with empty build defaults and rejects active build options" $ do
      let listed fields = "{\"list\":[\"fixture:variant\"]" <> fields <> "}"
      _ <- right (parseCreateConfig (listed ""))
      _ <- right (parseCreateConfig (listed ",\"from\":\"\",\"system\":\"\",\"files\":{},\"parameters\":{},\"messages\":[],\"capabilities\":[]"))
      _ <- right (parseCreateConfig "{\"list\":[],\"from\":\"base\",\"system\":\"override\"}")
      forM_ [",\"from\":\"base\"", ",\"system\":\"override\"", ",\"license\":\"\"", ",\"license\":[]",
             ",\"files\":{\"base.gguf\":\"" <> fixtureDigest <> "\"}", ",\"parameters\":{\"seed\":0}"] $ \fields ->
        parseCreateConfig (listed fields)
          `shouldSatisfy` either (Char8.isInfixOf "manifest list creation cannot be combined" . Char8.pack) (const False)

    it "stops pull framing on the first terminal record or caller stop" $ do
      model <- fixtureModel
      policy <- just (positiveByteCount 64)
      decode <- right (streamResponse (preparePullStream (PullInput model Nothing False)) 200)
      let progress = "{\"status\":\"pulling\"}\n"
          terminal = "{\"status\":\"success\"}\n"
          oversized = Char8.replicate 80 'x'
          status = progressStatus . replyValue
          drive = interpretStream policy decode status (\final -> Completed (status final) Nothing)
      forM_ ["{\n", oversized] $ \trailing ->
        drive False [progress <> terminal <> trailing, error "read after terminal"]
          `shouldBe` (["pulling"], Right (Completed "success" Nothing))
      drive True [progress <> oversized, error "read after stop"] `shouldBe` (["pulling"], Right CallerStopped)
      drive False [progress, "{\"error\":\"interrupted\"}"] `shouldBe`
        (["pulling"], Left (ProtocolFailure (ProviderError "interrupted")))
      drive False [progress] `shouldBe` (["pulling"], Left PrematureEOF)
      drive False [progress <> "{\n"] `shouldSatisfy` \result -> case result of
        (["pulling"], Left (ProtocolFailure (MalformedResponse _))) -> True
        _ -> False

    it "preserves copy warnings and distinguishes copy's optional body from delete's empty body" $ do
      model <- fixtureModel
      target <- just (mkModel "target")
      delete <- prepareDelete <$> just (mkDeleteRequest "fixture")
      let copy = prepareCopy (CopyRequest model target)
          (request, bytes) = singleRequest delete
      checkJSON (singleRequest copy) ConfiguredServer ConfiguredByExecutor "/api/copy"
        (JSONBytes "{\"destination\":\"target\",\"source\":\"fixture\"}")
      (requestMethod request, requestPath request, requestQuery request, requestDestination request,
        requestContentType request, bytes)
        `shouldBe` ("DELETE", "/api/delete", "", ConfiguredServer, Just "application/json", JSONBytes "{\"model\":\"fixture\"}")
      copied <- right (singleResponse copy 200)
      deleted <- right (singleResponse delete 200)
      interpretBody copied "" `shouldBe` Right Nothing
      fmap (fmap replyValue) (interpretBody copied "{\"status\":\"copied with a warning\"}")
        `shouldBe` Right (Just (CopyStatus "copied with a warning"))
      interpretBody copied " " `shouldSatisfy` malformed
      (const () <$> singleResponse delete 204) `shouldBe` Left (UnexpectedStatus 204)
      interpretBody deleted "" `shouldBe` Right ()
      forM_ [" \r\n", "{}"] $ \raw -> interpretBody deleted raw `shouldBe` Left UnexpectedBody

fixtureDigest :: BS.ByteString
fixtureDigest = "sha256:" <> BS.replicate 64 97
