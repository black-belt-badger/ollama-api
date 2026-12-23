{-# LANGUAGE OverloadedStrings #-}

module EmbeddingsSpec (spec) where

import Control.Monad (forM_)
import Data.List.NonEmpty (NonEmpty ((:|)))
import NativeTestSupport (checkJSON, fixtureModel, just, malformed, right)
import qualified Ollama.Embed as Embed
import Ollama.Native.Contracts
import Ollama.Native.Operations
import Test.Hspec

spec :: Spec
spec = do
  describe "native embedding runner" $ do
    it "selects a modern embedding runner for text, mixed media and load-only input" $ do
      model <- fixtureModel
      runner <- just (nonEmptyText "ggml")
      prompt <- just (nonEmptyText "hello")
      media <- right (mediaItem Nothing (Just "\NUL") Nothing)
      let options = defaultEmbedOptions {embedDimensions = Just 1, embedTruncate = Just False}
      forM_ [(TextInput (TextOne prompt), "\"hello\"", "{\"embeddings\":[[0.125]]}", [[0.125]]),
             (MediaBatch (EmbedText "" :| [EmbedMedia media]), "[\"\",{\"image\":\"AA==\"}]",
              "{\"embeddings\":[[-0.125],[0.25]]}", [[-0.125], [0.25]]),
             (EmptyBatch, "[]", "{\"model\":\"fixture\",\"embeddings\":[]}", [])] $ \(input, encoded, raw, expected) -> do
        request <- right (embedInput model input options)
        operation <- right (prepareEmbedWithRunner runner request)
        checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/api/embed" $ JSONBytes
          ("{\"model\":\"fixture\",\"input\":" <> encoded <> ",\"truncate\":false,\"dimensions\":1,\"runner\":\"ggml\"}")
        (const () <$> singleResponse operation 413) `shouldBe` Left (UnexpectedStatus 413)
        body <- right (singleResponse operation 200)
        reply <- right (interpretBody body raw)
        vectors (replyValue reply) `shouldBe` expected
        replyBytes reply `shouldBe` raw
        interpretBody body "{\"embeddings\":[[null]]}" `shouldSatisfy` malformed

  describe "prepared embeddings" $ do
    it "binds count to exact text bytes, keeps blank batch slots and retains the exact reply" $ do
      model <- fixtureModel
      hello <- just (nonEmptyText "hello")
      scalar <- right (embedInput model (TextInput (TextOne hello)) defaultEmbedOptions >>= prepareEmbed (PortableEmbed OllamaCloud))
      checkJSON (singleRequest scalar) OllamaCloud DirectCloudBearer "/api/embed" (JSONBytes "{\"model\":\"fixture\",\"input\":\"hello\"}")
      batch <- right (embedInput model (TextInput (TextBatch ("hello" :| [""])))
        (defaultEmbedOptions {embedTruncate = Just False, embedDimensions = Just 1}) >>= prepareEmbed (PortableEmbed ConfiguredServer))
      checkJSON (singleRequest batch) ConfiguredServer ConfiguredByExecutor "/api/embed"
        (JSONBytes "{\"model\":\"fixture\",\"input\":[\"hello\",\"\"],\"truncate\":false,\"dimensions\":1}")
      scalarBody <- right (singleResponse scalar 200)
      let mixedReply = "{\"error\":\"busy\",\"embeddings\":[[1]]}"
      right (Embed.decodeEmbed (Embed.SingleInput "hello") mixedReply) `shouldReturn` Left "busy"
      interpretBody scalarBody mixedReply `shouldSatisfy` malformed
      batchBody <- right (singleResponse batch 200)
      let raw = " { \"embeddings\": [[0.25],[-0.5]], \"total_duration\":17, \"future\":true }\r\n"
          one = "{\"embeddings\":[[0.25,-0.5]]}"
      oneReply <- right (interpretBody scalarBody one)
      vectorWidth (replyValue oneReply) `shouldBe` Just 2
      reply <- right (interpretBody batchBody raw)
      vectors (replyValue reply) `shouldBe` [[0.25],[-0.5]]
      embeddingTotalDuration (embeddingMetrics (replyValue reply)) `shouldBe` Just 17
      replyBytes reply `shouldBe` raw
      interpretBody scalarBody raw `shouldBe` Left (EmbeddingCardinality 1 2)
      interpretBody batchBody one `shouldBe` Left (EmbeddingCardinality 2 1)
      interpretBody batchBody "{\"embeddings\":[[]]}" `shouldBe` Left (EmbeddingCardinality 2 1)
      interpretBody batchBody "{\"embeddings\":[[1],[]]}" `shouldBe` Left (EmptyEmbeddingVector 1)
      interpretBody batchBody "{\"embeddings\":[[1],[2,3]]}" `shouldBe` Left (InconsistentEmbeddingWidth 1 1 2)
      interpretBody batchBody "{\"embeddings\":[[1],\"x\"]}" `shouldSatisfy` malformed
      interpretBody batchBody "{\"error\":\"runner failed\"}" `shouldBe` Left (ProviderError "runner failed")
      interpretBody batchBody "{\"error\":\"runner failed\",\"embeddings\":[]}" `shouldSatisfy` malformed

    it "reports an empty vector before an earlier width mismatch" $ do
      model <- fixtureModel
      request <- right (embedInput model (TextInput (TextBatch ("one" :| ["two", "three"]))) defaultEmbedOptions)
      operation <- right (prepareEmbed (PortableEmbed ConfiguredServer) request)
      body <- right (singleResponse operation 200)
      interpretBody body "{\"embeddings\":[[1],[2,3],[]]}" `shouldBe` Left (EmptyEmbeddingVector 2)

    it "permits media and an explicit zero-item batch only under the pinned local profile" $ do
      model <- fixtureModel
      let local = LocalEmbedExtensions
          portable = PortableEmbed ConfiguredServer
          request input = embedInput model input defaultEmbedOptions
      (const () <$> mediaItem (Just "") (Just "") Nothing) `shouldBe` Left EmptyMediaItem
      item <- right (mediaItem (Just "q") (Just "\NUL") (Just "\SOH"))
      mixed <- right (request (MediaBatch (EmbedText "q" :| [EmbedMedia item])))
      (const () <$> prepareEmbed portable mixed) `shouldBe` Left (UnsupportedEmbedInput portable)
      prepared <- right (prepareEmbed local mixed)
      checkJSON (singleRequest prepared) ConfiguredServer ConfiguredByExecutor "/api/embed"
        (JSONBytes "{\"model\":\"fixture\",\"input\":[\"q\",{\"text\":\"q\",\"image\":\"AA==\",\"audio\":\"AQ==\"}]}")
      mixedBody <- right (singleResponse prepared 200)
      fmap (vectors . replyValue) (interpretBody mixedBody "{\"embeddings\":[[0.25],[-0.5]]}") `shouldBe` Right [[0.25],[-0.5]]
      singleMedia <- right (request (MediaOne item) >>= prepareEmbed local)
      snd (singleRequest singleMedia) `shouldBe` JSONBytes
        "{\"model\":\"fixture\",\"input\":{\"text\":\"q\",\"image\":\"AA==\",\"audio\":\"AQ==\"}}"
      zero <- right (request EmptyBatch)
      (const () <$> prepareEmbed (PortableEmbed OllamaCloud) zero) `shouldBe` Left (UnsupportedEmbedInput (PortableEmbed OllamaCloud))
      empty <- right (prepareEmbed local zero)
      snd (singleRequest empty) `shouldBe` JSONBytes "{\"model\":\"fixture\",\"input\":[]}"
      emptyBody <- right (singleResponse empty 200)
      emptyReply <- right (interpretBody emptyBody "{\"model\":\"fixture\",\"embeddings\":[]}")
      (vectors (replyValue emptyReply), vectorWidth (replyValue emptyReply)) `shouldBe` ([], Nothing)
      interpretBody emptyBody "{\"embeddings\":[[]]}" `shouldBe` Left (EmbeddingCardinality 0 1)
      (const () <$> embedInput model EmptyBatch (defaultEmbedOptions {embedDimensions = Just 0}))
        `shouldBe` Left (NonPositiveDimensions 0)

    it "omits empty media fields and keeps whitespace-only text" $ do
      model <- fixtureModel
      forM_ [(Nothing, Nothing, Nothing), (Just "", Just "", Just "")] $ \(text, image, audio) ->
        (mediaItemFields <$> mediaItem text image audio) `shouldBe` Left EmptyMediaItem
      forM_
        [ ((Just " ", Just "", Just ""), (Just " ", Nothing, Nothing), "{\"text\":\" \"}")
        , ((Just "", Just "\NUL", Nothing), (Nothing, Just "\NUL", Nothing), "{\"image\":\"AA==\"}")
        , ((Nothing, Just "", Just "\SOH"), (Nothing, Nothing, Just "\SOH"), "{\"audio\":\"AQ==\"}")
        ] $ \((text, image, audio), fields, bytes) -> do
          item <- right (mediaItem text image audio)
          mediaItemFields item `shouldBe` fields
          operation <- right (embedInput model (MediaOne item) defaultEmbedOptions >>= prepareEmbed LocalEmbedExtensions)
          checkJSON (singleRequest operation) ConfiguredServer ConfiguredByExecutor "/api/embed"
            (JSONBytes ("{\"model\":\"fixture\",\"input\":" <> bytes <> "}"))

    it "checks requested vector width after count, emptiness and uniformity" $ do
      model <- fixtureModel
      request <- right (embedInput model (TextInput (TextBatch ("one" :| ["two"])))
        (defaultEmbedOptions {embedDimensions = Just 2}))
      forM_ [PortableEmbed ConfiguredServer, PortableEmbed OllamaCloud, LocalEmbedExtensions] $ \target -> do
        operation <- right (prepareEmbed target request)
        body <- right (singleResponse operation 200)
        let decode = interpretBody body
        fmap (vectorWidth . replyValue) (decode "{\"embeddings\":[[1,2],[3,4]]}") `shouldBe` Right (Just 2)
        decode "{\"embeddings\":[[1],[2]]}" `shouldBe` Left (InconsistentEmbeddingWidth 0 2 1)
        decode "{\"embeddings\":[[1],[2,3]]}" `shouldBe` Left (InconsistentEmbeddingWidth 1 1 2)
        decode "{\"embeddings\":[[1],[]]}" `shouldBe` Left (EmptyEmbeddingVector 1)
        decode "{\"embeddings\":[[]]}" `shouldBe` Left (EmbeddingCardinality 2 1)
        decode "{\"error\":\"denied\",\"future\":true}" `shouldBe` Left (ProviderError "denied")

  describe "prepared legacy embeddings" $ do
    it "encodes exactly one explicit prompt with the pinned field order and omission rules" $ do
      model <- fixtureModel
      options <- right (validateObject "{ \"temperature\":0.0, \"seed\":3 }")
      emptyOptions <- right (validateObject "{}")
      let request = LegacyEmbeddingsRequest model (Just "variant") "" Nothing Nothing
          plain = request {legacyEmbeddingsRunner = Nothing}
          check input = checkJSON (singleRequest (prepareLegacyEmbeddings input))
            ConfiguredServer ConfiguredByExecutor "/api/embeddings" . JSONBytes
      check plain "{\"model\":\"fixture\",\"prompt\":\"\",\"options\":null}"
      check (plain {legacyEmbeddingsRunner = Just "", legacyEmbeddingsOptions = Just emptyOptions})
        "{\"model\":\"fixture\",\"prompt\":\"\",\"options\":{}}"
      check (request {legacyEmbeddingsPrompt = "a\nb", legacyEmbeddingsKeepAlive = Just (KeepAliveString "5m"),
                      legacyEmbeddingsOptions = Just options})
        ("{\"model\":\"fixture\",\"runner\":\"variant\",\"prompt\":\"a\\nb\",\"keep_alive\":\"5m\","
          <> "\"options\":{ \"temperature\":0.0, \"seed\":3 }}")
      check (plain {legacyEmbeddingsKeepAlive = Just UnloadImmediately})
        "{\"model\":\"fixture\",\"prompt\":\"\",\"keep_alive\":0,\"options\":null}"
      check (plain {legacyEmbeddingsKeepAlive = Just KeepIndefinitely})
        "{\"model\":\"fixture\",\"prompt\":\"\",\"keep_alive\":-1,\"options\":null}"

    it "retains an ordered float64 vector and exact bytes, including the empty local reply" $ do
      model <- fixtureModel
      let prepare prompt = prepareLegacyEmbeddings (LegacyEmbeddingsRequest model Nothing prompt Nothing Nothing)
          raw = " { \"embedding\":[0.25,-0.5,16777217,1.7976931348623157e308,5e-324,1e-1000000], \"future\":true }\n"
      body <- right (singleResponse (prepare "sample") 200)
      reply <- right (interpretBody body raw)
      legacyEmbedding (replyValue reply) `shouldBe`
        [0.25, -0.5, 16777217, 1.7976931348623157e308, encodeFloat 1 (-1074), 0]
      replyBytes reply `shouldBe` raw
      loadBody <- right (singleResponse (prepare "") 200)
      (legacyEmbedding . replyValue <$> interpretBody loadBody "{\"embedding\":[]}") `shouldBe` Right []
      (legacyEmbedding . replyValue <$> interpretBody body "{\"embedding\":[]}") `shouldBe` Right []

    it "preserves the sign of float64 zeros and keeps the original response bytes" $ do
      model <- fixtureModel
      let prepared = prepareLegacyEmbeddings (LegacyEmbeddingsRequest model Nothing "sample" Nothing Nothing)
          raw = " { \"future\":{\"embedding\":[0]}, \"emb\\u0065dding\" : "
            <> "[ -0 , 0, -0.0, -0e20, -0E-3, -0.00E+01, -1e-1000000, 1 ] }\n"
      body <- right (singleResponse prepared 200)
      reply <- right (interpretBody body raw)
      let values = legacyEmbedding (replyValue reply)
      values `shouldBe` [0, 0, 0, 0, 0, 0, 0, 1]
      map isNegativeZero values `shouldBe` [True, False, True, True, True, True, True, False]
      replyBytes reply `shouldBe` raw

    it "requires a JSON body at status 200 and rejects invalid envelopes and components" $ do
      model <- fixtureModel
      let prepared = prepareLegacyEmbeddings (LegacyEmbeddingsRequest model Nothing "sample" Nothing Nothing)
      forM_ [201, 204, 400, 404, 500] $ \status ->
        (() <$ singleResponse prepared status) `shouldBe` Left (UnexpectedStatus status)
      body <- right (singleResponse prepared 200)
      interpretBody body "" `shouldBe` Left MissingBody
      interpretBody body "{\"error\":\"runner failed\"}" `shouldBe` Left (ProviderError "runner failed")
      forM_
        [ " ", "[]", "{}", "{\"embeddings\":[[1]]}", "{\"embedding\":null}", "{\"embedding\":1}"
        , "{\"embedding\":{}}", "{\"embedding\":[[1]]}", "{\"embedding\":[1,\"2\"]}", "{\"embedding\":[null]}"
        , "{\"embedding\":[true]}", "{\"embedding\":[NaN]}", "{\"embedding\":[Infinity]}"
        , "{\"embedding\":[1,1.7976931348623159e308]}", "{\"embedding\":[-1e1000000]}"
        , "{\"embedding\":[1e9223372036854775808]}", "{\"embedding\":[],\"emb\\u0065dding\":[]}"
        , "{\"embedding\":[],\"future\":{\"x\":1,\"x\":2}}", "{\"embedding\":[]}{}"
        , "{\"error\":null}", "{\"error\":\"runner failed\",\"embedding\":[]}"
        , "{\"embedding\":null,\"error\":\"runner failed\"}", "{\"error\":\"a\",\"error\":\"b\"}"
        ] $ \invalid -> interpretBody body invalid `shouldSatisfy` malformed
