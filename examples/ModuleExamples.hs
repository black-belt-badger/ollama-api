{-# LANGUAGE OverloadedStrings #-}

module ModuleExamples (moduleRecipes) where

import qualified Data.Aeson.Encoding as Encoding
import qualified Data.Text as Text
import qualified Data.Text.Encoding as Text
import EndpointRecipes (catalogFixture, decisionFixture, decisionRequest, searchFixture, usageFixture, usageQuery)
import qualified Ollama.Account as Account
import qualified Ollama.BlobDigest as Blob
import qualified Ollama.Chat as Chat
import qualified Ollama.Delete as Delete
import qualified Ollama.Embed as Embed
import qualified Ollama.Endpoint as Endpoint
import qualified Ollama.Generate as Generate
import qualified Ollama.GenerationFields as Fields
import qualified Ollama.Image as Image
import qualified Ollama.JSON as JSON
import qualified Ollama.Model as Model
import qualified Ollama.Models as Models
import qualified Ollama.Native as Native
import qualified Ollama.Native.Contracts as Contracts
import qualified Ollama.Native.Framing as Framing
import qualified Ollama.Reply as Reply
import qualified Ollama.SystemOne as SystemOne
import qualified Ollama.Web as Web
import QuickstartCheck (helloFixture)
import Recipe (Recipe, checked, require, verified)

moduleRecipes :: [Recipe]
moduleRecipes =
  [ ("Native.Framing", framing)
  , ("Account", account)
  , ("BlobDigest", blob)
  , ("Chat", chat)
  , ("Delete", deletion)
  , ("Embed", embed)
  , ("Endpoint", endpoint)
  , ("Generate", generate)
  , ("GenerationFields", generationFields)
  , ("Image", image)
  , ("JSON", jsonObject)
  , ("Model", modelExample)
  , ("Models", models)
  , ("Native", native)
  , ("Reply", reply)
  , ("SystemOne", systemOne)
  , ("Web", web)
  ]

modelFixture :: Either String Model.Model
modelFixture = require "model name" (Model.mkModel "fixture")

-- Native.Framing: keep the pending framer between reads, then inspect the remainder.
framing :: Either String [String]
framing = do
  limit <- require "positive frame limit" (Framing.positiveByteCount 32)
  partial <- checked "First read" (Framing.frameNext (Framing.startFraming limit) "{\"n\":")
  pending <- case partial of
    Framing.NeedInput next -> Right next
    Framing.Frame _ _ -> Left "Expected a split record"
  second <- checked "Second read" (Framing.frameNext pending "1}\n{\"n\":2}")
  verified (Framing.Frame "{\"n\":1}" "{\"n\":2}") second

-- Account: the lower-level query includes its leading question mark.
account :: Either String [String]
account = do
  decoded <- checked "Usage JSON" (Account.decodeUsage usageQuery usageFixture)
  value <- checked "Usage provider" decoded
  verified ("?range=7d&scope=self", 8)
    (Account.encodeUsageQuery usageQuery, length (Account.usageBuckets (Reply.replyValue value)))

-- BlobDigest: normalize uppercase hex before building the path.
blob :: Either String [String]
blob = do
  digest <- checked "Blob digest" (Blob.parseBlobDigest ("sha256:" <> Text.replicate 64 "A"))
  verified ("/api/blobs/sha256:" <> Text.encodeUtf8 (Text.replicate 64 "a")) (Blob.blobPath digest)

-- Chat: the legacy decoder projects one assistant chunk and the done bit.
chat :: Either String [String]
chat = do
  model <- modelFixture
  let request = Chat.mkChatRequest model [Chat.UserMessage "Say hello" []] False
  decoded <- checked "Chat JSON" (Chat.decodeChatResponse False False helloFixture)
  case decoded of
    Chat.ChatProviderError problem -> Left (Text.unpack problem)
    Chat.ChatReply chunk -> verified
      ("{\"model\":\"fixture\",\"messages\":[{\"role\":\"user\",\"content\":\"Say hello\"}],\"stream\":false}",
       "Hello!", True)
      (Chat.encodeChatRequest request, Chat.chatContent chunk, Chat.chatDone chunk)

-- Delete: status validation belongs to the caller of this older codec.
deletion :: Either String [String]
deletion = do
  request <- require "delete name" (Delete.mkDeleteRequest "fixture-copy")
  result <- checked "Empty success body" (Delete.decodeDeleteSuccessBody "")
  verified ("{\"model\":\"fixture-copy\"}", ()) (Delete.encodeDeleteRequest request, result)

-- Embed: the input is also supplied to the legacy decoder for cardinality checks.
embed :: Either String [String]
embed = do
  model <- modelFixture
  let input = Embed.SingleInput "red"
  request <- checked "Embed request" (Embed.mkEmbedRequest model input True Nothing Nothing Nothing)
  decoded <- checked "Embedding JSON" (Embed.decodeEmbed input "{\"embeddings\":[[1,0]]}")
  result <- checked "Embedding provider" decoded
  verified ("{\"model\":\"fixture\",\"input\":\"red\",\"truncate\":true}", [[1, 0]])
    (Embed.encodeEmbed request, Embed.vectors (Reply.replyValue result))

endpoint :: Either String [String]
endpoint = verified [("POST", "/api/chat"), ("POST", "/api/generate")]
  (map methodAndPath [Chat.chatEndpoint, Generate.generateEndpoint])
  where
    methodAndPath descriptor = (Endpoint.endpointMethod descriptor, Endpoint.endpointPath descriptor)

generate :: Either String [String]
generate = do
  decoded <- checked "Generate JSON" (Generate.decodeGenerateResponse "{\"response\":\"Blue sky.\",\"done\":true}")
  case decoded of
    Generate.ProviderError problem -> Left (Text.unpack problem)
    Generate.Generated chunk -> verified "Blue sky." (Generate.responseText chunk)

generationFields :: Either String [String]
generationFields = verified "{\"keep_alive\":0}"
  (Encoding.encodingToLazyByteString (Encoding.pairs (Fields.keepAliveField Fields.UnloadImmediately)))

-- A compatible profile can deliver an image before its terminal record.
image :: Either String [String]
image = do
  first <- frame "{\"completed\":1,\"total\":2,\"image\":\"YWJj\"}"
  final <- frame "{\"done\":true}"
  pending <- checked "Collect image" (Image.gatherImage Nothing first)
  bytes <- checked "Complete image" (Image.completeImage pending final)
  verified "abc" bytes
  where
    frame raw = do
      decoded <- checked "Image JSON" (Image.decodeImageFrame raw)
      Reply.replyValue <$> checked "Image provider" decoded

jsonObject :: Either String [String]
jsonObject = do
  let raw = "{ \"temperature\":0 }"
  options <- checked "Options object" (JSON.validateObject raw)
  verified "{ \"temperature\":0 }" (Encoding.encodingToLazyByteString (JSON.objectEncoding options))

modelExample :: Either String [String]
modelExample = do
  model <- modelFixture
  -- Same opaque Model type and validator through either import.
  verified (Just model, "fixture", "fixture")
    (Contracts.mkModel "fixture", Model.modelText model, Contracts.modelText model)

models :: Either String [String]
models = do
  decoded <- checked "Catalog JSON" (Models.decodeModels catalogFixture)
  result <- checked "Catalog provider" decoded
  verified [Just "fixture"] (map Models.availableName (Reply.replyValue result))

native :: Either String [String]
native = do
  decoded <- checked "Progress JSON" (Native.decodeProgress "{\"status\":\"downloading\",\"completed\":2,\"total\":4}")
  result <- checked "Progress provider" decoded
  let progress = Reply.replyValue result
  verified ("downloading", Just 2, Just 4)
    (Native.progressStatus progress, Native.progressCompleted progress, Native.progressTotal progress)

reply :: Either String [String]
reply = do
  let raw = " { \"version\":\"0.1.2\" } "
  decoded <- checked "Version JSON" (Native.decodeVersion raw)
  result <- checked "Version provider" decoded
  verified (Native.ServerVersion "0.1.2", raw) (Reply.replyValue result, Reply.replyBytes result)

systemOne :: Either String [String]
systemOne = do
  request <- decisionRequest
  decoded <- checked "Decision JSON" (SystemOne.decodeSystemOneResponse request decisionFixture)
  result <- checked "Decision provider" decoded
  verified [("ready", SystemOne.NoulAnswer 0.75)] (SystemOne.systemOneAnswers result)

web :: Either String [String]
web = do
  request <- checked "Search request" (Web.mkSearchRequest "fixture" (Just 2))
  decoded <- checked "Search JSON" (Web.decodeSearch searchFixture)
  result <- checked "Search provider" decoded
  let titles = map (\(Web.SearchResult title _ _) -> title) (Reply.replyValue result)
  verified ("{\"max_results\":2,\"query\":\"fixture\"}", [Just "First hit", Just "Second hit"])
    (Web.encodeSearch request, titles)
