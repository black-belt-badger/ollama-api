{-# LANGUAGE OverloadedStrings #-}

module ServiceSpec (spec) where

import Control.Monad (forM_)
import Data.Aeson (eitherDecodeStrict')
import Data.ByteString (ByteString)
import qualified Data.ByteString.Char8 as Char8
import qualified Data.Text.Encoding as Text (decodeUtf8)
import NativeTestSupport (checkBodyless, checkGet, checkJSON, checkOnly200, malformed, right)
import Ollama.Native.Contracts
import Ollama.Reply (WireTime (..))
import Ollama.Native.Operations
import Test.Hspec

spec :: Spec
spec = do
  describe "prepared account and hosted web" $ do
    it "keeps usage's ordered query, account identity and requested bucket checks together" $ do
      let query = UsageQuery Days7 Team True
          local = prepareUsage ConfiguredServer query
          cloud = prepareUsage OllamaCloud query
          encoded = "range=7d&scope=team&group_by=model"
          prefix = "{\"range\":\"7d\",\"scope\":\"team\",\"granularity\":\"day\",\"group_by\":\"model\","
            <> "\"from\":\"2026-01-01T00:00:00Z\",\"until\":\"2026-01-08T12:00:00Z\","
            <> "\"totals\":{\"request_count\":0},\"buckets\":["
          days = map usageBucketFixture [1 .. 8]
          document buckets = prefix <> Char8.intercalate "," buckets <> "]}"
      checkGet (singleRequest local) ConfiguredServer SignedInServerAccount "/api/usage" encoded
      checkGet (singleRequest cloud) OllamaCloud DirectCloudBearer "/api/usage" encoded
      requestPath (fst (singleRequest local)) <> "?" <> requestQuery (fst (singleRequest local))
        `shouldBe` "/api/usage?range=7d&scope=team&group_by=model"
      body <- right (singleResponse local 200)
      let raw = document days
      reply <- right (interpretBody body raw)
      let usage = replyValue reply
      (usageRange usage, usageScope usage, usageGroupBy usage, length (usageBuckets usage))
        `shouldBe` (Days7, Team, Just "model", 8)
      replyBytes reply `shouldBe` raw
      forM_ [UsageQuery Days30 Team True, UsageQuery Days7 Self True, UsageQuery Days7 Team False] $ \other -> do
        mismatched <- right (singleResponse (prepareUsage OllamaCloud other) 200)
        interpretBody mismatched raw `shouldSatisfy` malformed
      interpretBody body (document (usageBucketFixture 2 : drop 1 days)) `shouldSatisfy` malformed
      interpretBody body (document (take 7 days)) `shouldSatisfy` malformed

    it "validates optional token counts in every usage summary, group and remainder" $ do
      let document totals bucketAt = "{\n\"range\":\"7d\",\"scope\":\"team\",\"granularity\":\"day\",\"group_by\":\"model\","
            <> "\"from\":\"2026-01-01T00:00:00Z\",\"until\":\"2026-01-08T12:00:00Z\",\"totals\":{"
            <> totals <> "},\"buckets\":[" <> Char8.intercalate "," (map bucketAt [1 .. 8]) <> "]}\n"
          summary count own group remainder = "\"request_count\":" <> count <> own
            <> ",\"groups\":[{\"model\":\"fixture\",\"request_count\":1" <> group
            <> "}],\"remainder\":{\"request_count\":2" <> remainder <> "}"
          nulls = ",\"input_tokens\":null,\"cached_input_tokens\":null,\"output_tokens\":null"
          mixed = ",\"usage_usd\":0.125,\"input_tokens\":7,\"cached_input_tokens\":null,\"output_tokens\":0"
          expected = UsageSummary (UsageMetrics 4 (Just 0.125) (Just 7) Nothing (Just 0))
            (Just [("fixture", UsageMetrics 1 Nothing Nothing Nothing Nothing)])
            (Just (UsageMetrics 2 Nothing Nothing Nothing Nothing))
          raw = document (summary "4" mixed nulls ",\"usage_usd\":null")
            (\day -> usageBucketWith day (summary "4" mixed "" nulls))
          blank = summary "3" "" "" ""
          bucket day = usageBucketWith day blank
      forM_ [ConfiguredServer, OllamaCloud] $ \destination -> do
        body <- right (singleResponse (prepareUsage destination (UsageQuery Days7 Team True)) 200)
        reply <- right (interpretBody body raw)
        replyBytes reply `shouldBe` raw
        eitherDecodeStrict' raw `shouldBe` Right (replyDocument reply)
        usageTotals (replyValue reply) `shouldBe` expected
        [measurements | UsageBucket _ _ _ measurements <- usageBuckets (replyValue reply)]
          `shouldBe` replicate 8 expected
        let impossible = summary "0" "" "" ""
        interpretBody body (document impossible bucket) `shouldSatisfy` malformed
        interpretBody body (document blank (\day -> usageBucketWith day impossible)) `shouldSatisfy` malformed
        let precise = ",\"usage_usd\":" <> Char8.replicate 512 '1' <> "e+1"
            usageAmount bytes = usageValue . summaryMetrics . usageTotals . replyValue <$> interpretBody body bytes
        control <- right (usageAmount (document (summary "3" precise "" "") bucket))
        control `shouldSatisfy` (/= Nothing)
        forM_ [nulls <> precise, precise <> nulls] $ \fields ->
          usageAmount (document (summary "3" fields "" "") bucket) `shouldBe` Right control
        forM_ ["input_tokens", "cached_input_tokens", "output_tokens"] $ \field -> do
          let bad = ",\"" <> field <> "\":-1"
          forM_ [summary "3" bad "" "", summary "3" "" bad "", summary "3" "" "" bad] $ \invalid -> do
            interpretBody body (document invalid bucket) `shouldSatisfy` malformed
            forM_ [1 .. 8] $ \target ->
              interpretBody body (document blank (\day -> if day == target then usageBucketWith day invalid else bucket day))
                `shouldSatisfy` malformed
          interpretBody body (document (summary "3" bad nulls "") bucket) `shouldSatisfy` malformed
        interpretBody body (document (summary "3" ",\"input_tokens\":null,\"input_tokens\":0" "" "") bucket)
          `shouldSatisfy` malformed
        other <- right (singleResponse (prepareUsage destination (UsageQuery Days7 Self True)) 200)
        interpretBody other raw `shouldSatisfy` malformed

    it "binds balance and both hosted web requests to their metadata and result types" $ do
      search <- prepareWebSearch <$> right (mkSearchRequest "fixture" (Just 2))
      fetch <- prepareWebFetch <$> right (mkFetchRequest "https://example.com/hello")
      let localBalance = prepareBalance ConfiguredServer
          cloudBalance = prepareBalance OllamaCloud
      checkGet (singleRequest localBalance) ConfiguredServer SignedInServerAccount "/api/balance" ""
      checkGet (singleRequest cloudBalance) OllamaCloud DirectCloudBearer "/api/balance" ""
      checkJSON (singleRequest search) OllamaCloud DirectCloudBearer "/api/web_search" (JSONBytes "{\"max_results\":2,\"query\":\"fixture\"}")
      checkJSON (singleRequest fetch) OllamaCloud DirectCloudBearer "/api/web_fetch" (JSONBytes "{\"url\":\"https://example.com/hello\"}")
      balanceBody <- right (singleResponse cloudBalance 200)
      searchBody <- right (singleResponse search 200)
      fetchBody <- right (singleResponse fetch 200)
      fmap replyValue (interpretBody balanceBody "{\"purchased\":{\"balance_usd\":2.50}}")
        `shouldBe` Right (Balance IncludedUnavailable (Just 2.5))
      fmap replyValue (interpretBody searchBody "{\"results\":[{\"title\":\"hit\"}]}")
        `shouldBe` Right [SearchResult (Just "hit") Nothing Nothing]
      fmap replyValue (interpretBody fetchBody "{\"title\":\"page\",\"links\":[]}")
        `shouldBe` Right (FetchResult (Just "page") Nothing (Just []))
      interpretBody fetchBody "{\"error\":\"denied\"}" `shouldBe` Left (ProviderError "denied")

    it "checks the hosted search limit and applies the same ceiling to the configured-server proxy" $ do
      forM_ [0, -1, 11] $ \size ->
        mkSearchRequest "fixture" (Just size) `shouldSatisfy` either (const True) (const False)
      forM_ [(Just 1, 1), (Just 10, 10), (Nothing, 5)] $ \(requested, limit) -> do
        request <- right (mkSearchRequest "fixture" requested)
        let reply n = "{\"results\":[" <> Char8.intercalate "," (replicate n "{\"future\":true}") <> "]}"
            mixed = "{\"error\":\"denied\",\"results\":[]}"
            errorOnly = "{\"error\":\"denied\",\"future\":true}"
        forM_ [(prepareWebSearch request, "denied"), (prepareWebSearchExperimental request, "local Ollama returned an error")] $
          \(operation, message) -> do
            body <- right (singleResponse operation 200)
            fmap replyBytes (interpretBody body (reply limit)) `shouldBe` Right (reply limit)
            interpretBody body (reply (limit + 1)) `shouldSatisfy` malformed
            interpretBody body mixed `shouldSatisfy` malformed
            interpretBody body errorOnly `shouldBe` Left (ProviderError message)

    it "retains account UTC spelling and accepts leap seconds only at UTC month-end" $ do
      balance <- right (singleResponse (prepareBalance OllamaCloud) 200)
      let replyAt time = "{\"included\":{\"period\":{\"from\":\"" <> time <> "\"}}}"
          instant = "2016-12-31T23:59:60.5Z"
      forM_ ["2017-01-01T12:34:56Z", "2017-01-01T12:34:56.15+00:00", instant] $ \time -> do
        reply <- right (interpretBody balance (replyAt time))
        case replyValue reply of
          Balance (IncludedCredits _ _ (Just (Period (Just (WireTime spelling _)) Nothing))) _ ->
            spelling `shouldBe` Text.decodeUtf8 time
          other -> expectationFailure ("expected credit period timestamp, got " <> show other)
        replyBytes reply `shouldBe` replyAt time
      forM_ [ "2016-12-31T12:34:60Z", "2016-12-30T23:59:60+00:00"
            , "2017-01-01T12:34:56+01:00", "20170101T123456Z"] $ \time ->
        interpretBody balance (replyAt time) `shouldSatisfy` malformed

  describe "configured-server account and experimental operations" $ do
    it "decodes the local whoami profile and redacts its failure envelopes" $ do
      checkBodyless (singleRequest prepareMe) "POST" ConfiguredServer SignedInServerAccount "/api/me" ""
      body <- right (singleResponse prepareMe 200)
      let fixtureId = "00000000-0000-0000-0000-000000000001"
          required = "{\"id\":\"" <> fixtureId <> "\",\"email\":\"fixture@example.test\",\"name\":\"fixture\""
          full = required <> ",\"bio\":\"A bio\",\"avatarurl\":\"https://example.test/avatar\","
            <> "\"firstname\":\"Test\",\"lastname\":\"Account\",\"plan\":\"pro\",\"future\":1}"
          basic = required <> ",\"plan\":\"free\"}"
      reply <- right (interpretBody body full)
      replyBytes reply `shouldBe` full
      replyValue reply `shouldBe` UserResponse (Text.decodeUtf8 fixtureId) "fixture@example.test" "fixture"
        (Just "A bio") (Just "https://example.test/avatar") (Just "Test") (Just "Account") "pro"
      fmap replyValue (interpretBody body basic) `shouldBe` Right
        (UserResponse (Text.decodeUtf8 fixtureId) "fixture@example.test" "fixture" Nothing Nothing Nothing Nothing "free")
      interpretBody body "" `shouldBe` Left MissingBody
      forM_ ["null", "{}", required <> "}", required <> ",\"plan\":\" \"}",
        required <> ",\"plan\":\"pro\",\"bio\":null}",
        "{\"id\":\"invalid\",\"email\":\"\",\"name\":\"fixture\",\"plan\":\"pro\"}"] $ \raw ->
        interpretBody body raw `shouldSatisfy` malformed
      checkLocalFailures prepareMe
        [ (401, "{\"error\":\"unauthorized\",\"signin_url\":\"https://example.test/connect?key=synthetic-secret\"}")
        , (500, "{\"error\":\"error getting authorization details\"}")
        , (503, "{\"error\":\"account unavailable\"}")
        ]

    it "prepares both session routes and requires JSON null for success" $ do
      alias <- right (prepareDisconnect "Ab0-_cdEF9")
      forM_ [("POST", "/api/signout", prepareSignout), ("DELETE", "/api/user/keys/Ab0-_cdEF9", alias)] $
        \(method, path, operation) -> do
          checkBodyless (singleRequest operation) method ConfiguredServer SignedInServerAccount path ""
          body <- right (singleResponse operation 200)
          interpretBody body " \r\nnull\t" `shouldBe` Right ()
          interpretBody body "" `shouldBe` Left MissingBody
          forM_ [" ", "{}", "[]", "true", "\"null\"", "null null", "{\"error\":null}"] $ \raw ->
            interpretBody body raw `shouldSatisfy` malformed
          checkLocalFailures operation
            [(401, "{\"error\":\"you are not currently signed in\"}"),
             (500, "{\"error\":\"there was an error signing out\"}")]
      forM_ ["", ".", "..", "a/b", "a\\b", "a?query", "a#fragment", "a%2fb", "%252F", "a=", "a+b",
        "a b", "a\r\nb", "a\NULb", "é", "Ａ"] $ \key ->
        (const () <$> prepareDisconnect key) `shouldBe` Left InvalidEncodedKey

    it "uses the same JSON payloads for the two local web proxies and direct cloud" $ do
      search <- right (mkSearchRequest "fixture" (Just 2))
      defaultSearch <- right (mkSearchRequest "fixture" Nothing)
      fetch <- right (mkFetchRequest "https://example.test/page")
      let localSearch = prepareWebSearchExperimental search
          localFetch = prepareWebFetchExperimental fetch
      checkJSON (singleRequest localSearch) ConfiguredServer SignedInServerAccount "/api/experimental/web_search"
        (JSONBytes "{\"max_results\":2,\"query\":\"fixture\"}")
      checkJSON (singleRequest localFetch) ConfiguredServer SignedInServerAccount "/api/experimental/web_fetch"
        (JSONBytes "{\"url\":\"https://example.test/page\"}")
      snd (singleRequest (prepareWebSearchExperimental defaultSearch)) `shouldBe` JSONBytes "{\"query\":\"fixture\"}"
      forM_ [(singleRequest localSearch, singleRequest (prepareWebSearch search)),
             (singleRequest localFetch, singleRequest (prepareWebFetch fetch))] $ \((local, bytes), (direct, directBytes)) -> do
        (requestIdentity local, requestIdentity direct, bytes) `shouldBe` (SignedInServerAccount, DirectCloudBearer, directBytes)
      searchBody <- right (singleResponse localSearch 200)
      fetchBody <- right (singleResponse localFetch 200)
      let searchReply = "{\"results\":[{\"title\":\"Hit\",\"url\":\"https://example.test/page\",\"content\":\"Snippet\"}]}"
          fetchReply = "{\"title\":\"Page\",\"content\":\"Text\",\"links\":[\"https://example.test/next\"]}"
      found <- right (interpretBody searchBody searchReply)
      fetched <- right (interpretBody fetchBody fetchReply)
      (replyBytes found, replyValue found) `shouldBe`
        (searchReply, [SearchResult (Just "Hit") (Just "https://example.test/page") (Just "Snippet")])
      (replyBytes fetched, replyValue fetched) `shouldBe`
        (fetchReply, FetchResult (Just "Page") (Just "Text") (Just ["https://example.test/next"]))
      fmap replyValue (interpretBody searchBody "{\"results\":[]}") `shouldBe` Right []
      fmap replyValue (interpretBody fetchBody "{\"title\":\"Page\",\"content\":\"Text\"}")
        `shouldBe` Right (FetchResult (Just "Page") (Just "Text") Nothing)
      interpretBody searchBody "{\"error\":\"synthetic-secret\",\"results\":[]}"
        `shouldBe` Left (MalformedResponse "invalid local Ollama response")
      interpretBody searchBody "{\"results\":[{\"url\":17}]}" `shouldSatisfy` malformed
      interpretBody fetchBody "{\"links\":[null]}" `shouldSatisfy` malformed
      let failures operation =
            [ (400, "{\"error\":\"missing request body\"}")
            , (403, "{\"error\":\"ollama cloud is disabled: " <> operation <> " is unavailable\"}")
            , (429, "{\"error\":\"rate limit exceeded\"}")
            , (500, "{\"error\":\"unable to construct upstream request\"}")
            , (502, "{\"error\":\"upstream error containing synthetic-secret\"}")
            ]
          searchFailures =
            (401, "{\"error\":\"unauthorized\",\"signin_url\":\"https://example.test/connect?key=synthetic-secret\"}")
              : failures "web search"
      checkLocalFailures localSearch searchFailures
      forM_ (map fst searchFailures) $ \status -> do
        body <- right (singleResponse localSearch status)
        interpretBody body "{\"error\":\"synthetic-secret\",\"future\":true}"
          `shouldBe` Left (ProviderError "local Ollama returned an error")
        forM_ ["{\"error\":\"synthetic-secret\",\"results\":[],\"future\":true}", searchReply] $ \invalid ->
          interpretBody body invalid `shouldBe` Left (MalformedResponse "invalid local Ollama response")
      checkLocalFailures localFetch ((401, "{\"error\":\"unauthorized\"}") : failures "web fetch")

    it "decodes ordered recommendation children with their optional cache metadata" $ do
      checkGet (singleRequest prepareModelRecommendations) ConfiguredServer ConfiguredByExecutor
        "/api/experimental/model-recommendations" ""
      checkOnly200 prepareModelRecommendations
      body <- right (singleResponse prepareModelRecommendations 200)
      let required = "{\"model\":\"fixture:cloud\",\"description\":\"Remote fixture\""
          rich = required <> ",\"context_length\":262144,\"max_output_tokens\":32768,\"required_plan\":\"pro\","
            <> "\"thinking\":{\"values\":[false,\"low\",\"high\"],\"default\":\"high\"}}"
          sized = "{\"model\":\"fixture-local\",\"description\":\"Local fixture\",\"vram_bytes\":8589934592}"
          partial = "{\"model\":\"fixture-other\",\"description\":\"\",\"thinking\":{\"values\":null,\"default\":null}}"
          document entries = "{\"recommendations\":[" <> Char8.intercalate "," entries <> "]}"
          raw = document [rich, sized, partial]
      reply <- right (interpretBody body raw)
      replyBytes reply `shouldBe` raw
      recommendations (replyValue reply) `shouldBe`
        [ ModelRecommendation "fixture:cloud" "Remote fixture" (Just 262144) (Just 32768) Nothing (Just "pro")
            (Just (RecommendationThinking (Just [ThinkingToggle False, ThinkingLevel "low", ThinkingLevel "high"])
              (Just (ThinkingLevel "high"))))
        , ModelRecommendation "fixture-local" "Local fixture" Nothing Nothing (Just 8589934592) Nothing Nothing
        , ModelRecommendation "fixture-other" "" Nothing Nothing Nothing Nothing (Just (RecommendationThinking Nothing Nothing))
        ]
      fmap replyValue (interpretBody body (document [])) `shouldBe` Right (ModelRecommendations [])
      interpretBody body "" `shouldBe` Left MissingBody
      forM_ ["{\"recommendations\":null}", document ["{}"],
        document [required <> ",\"context_length\":1.25}"], document [required <> ",\"vram_bytes\":9223372036854775808}"]] $ \invalid ->
          interpretBody body invalid `shouldSatisfy` malformed
      checkLocalFailures prepareModelRecommendations []

    it "retains ordered recommendations and reply bytes when a thinking descriptor is unsupported" $ do
      body <- right (singleResponse prepareModelRecommendations 200)
      let raw = "{\n\"recommendations\":["
            <> "{\"model\":\"mixed-values\",\"description\":\"Mixed values\",\"vram_bytes\":8589934592,"
            <> "\"thinking\":{\"values\":[false,null],\"default\":false}},"
            <> "{\"model\":\"boolean\",\"description\":\"Boolean thinking\","
            <> "\"thinking\":{\"values\":[false,true],\"default\":true}},"
            <> "{\"model\":\"numeric-default\",\"description\":\"Numeric default\","
            <> "\"thinking\":{\"values\":[false],\"default\":7}},"
            <> "{\"model\":\"contradictory\",\"description\":\"Unsupported default\","
            <> "\"thinking\":{\"values\":[\"low\"],\"default\":\"high\"}}]}\n"
      reply <- right (interpretBody body raw)
      replyBytes reply `shouldBe` raw
      recommendations (replyValue reply) `shouldBe`
        [ ModelRecommendation "mixed-values" "Mixed values" Nothing Nothing (Just 8589934592) Nothing Nothing
        , ModelRecommendation "boolean" "Boolean thinking" Nothing Nothing Nothing Nothing
            (Just (RecommendationThinking (Just [ThinkingToggle False, ThinkingToggle True]) (Just (ThinkingToggle True))))
        , ModelRecommendation "numeric-default" "Numeric default" Nothing Nothing Nothing Nothing Nothing
        , ModelRecommendation "contradictory" "Unsupported default" Nothing Nothing Nothing Nothing Nothing
        ]

    it "requires nonnegative recommendation estimates while retaining zero and null estimates" $ do
      body <- right (singleResponse prepareModelRecommendations 200)
      let document fields = "{\"recommendations\":[{\"model\":\"fixture:cloud\",\"description\":\"Cloud\","
            <> "\"context_length\":262144,\"max_output_tokens\":32768},"
            <> "{\"model\":\"fixture-local\",\"description\":\"Local\",\"thinking\":{\"default\":7}" <> fields <> "}]}"
          raw = document ",\"context_length\":0,\"max_output_tokens\":null,\"vram_bytes\":0"
      reply <- right (interpretBody body raw)
      replyBytes reply `shouldBe` raw
      recommendations (replyValue reply) `shouldBe`
        [ ModelRecommendation "fixture:cloud" "Cloud" (Just 262144) (Just 32768) Nothing Nothing Nothing
        , ModelRecommendation "fixture-local" "Local" (Just 0) Nothing (Just 0) Nothing Nothing
        ]
      forM_ ["context_length", "max_output_tokens", "vram_bytes"] $ \field -> do
        let decode value = interpretBody body (document (",\"" <> field <> "\":" <> value))
        decode "-1" `shouldSatisfy` malformed
        fmap (last . recommendations . replyValue) (decode "null")
          `shouldBe` Right (ModelRecommendation "fixture-local" "Local" Nothing Nothing Nothing Nothing Nothing)

checkLocalFailures :: (Eq a, Show a) => PreparedSingle a -> [(Int, ByteString)] -> Expectation
checkLocalFailures operation failures = do
  forM_ ((200, "{\"error\":\"synthetic-secret\",\"signin_url\":\"https://example.test/connect?key=synthetic-secret\"}") : failures) $
    \(status, raw) -> do
      body <- right (singleResponse operation status)
      interpretBody body raw `shouldBe` Left (ProviderError "local Ollama returned an error")
      forM_ ["{\"error\":false}", "{\"error\":\"a\",\"error\":\"b\"}",
        "{\"synthetic-secret\":1,\"synthetic-secret\":2}"] $ \invalid ->
          interpretBody body invalid `shouldBe` Left (MalformedResponse "invalid local Ollama response")
      if status == 200 then pure () else do
        interpretBody body "" `shouldBe` Left MissingBody
        interpretBody body "null" `shouldSatisfy` malformed
  forM_ [199, 201, 202, 204, 299, 300, 404, 418] $ \status ->
    (const () <$> singleResponse operation status) `shouldBe` Left (UnexpectedStatus status)

usageBucketFixture :: Int -> ByteString
usageBucketFixture day = usageBucketWith day "\"request_count\":0"

usageBucketWith :: Int -> ByteString -> ByteString
usageBucketWith day summary =
  "{\"from\":\"" <> midnight day <> "\",\"until\":\"" <> untilTime <> "\"," <> summary
    <> (if day == 8 then ",\"partial\":true}" else "}")
  where
    midnight dayNumber = "2026-01-0" <> Char8.pack (show dayNumber) <> "T00:00:00Z"
    untilTime = if day == 8 then "2026-01-08T12:00:00Z" else midnight (day + 1)
