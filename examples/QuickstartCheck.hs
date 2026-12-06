{-# LANGUAGE OverloadedStrings #-}

module QuickstartCheck (helloInput, helloRequest, helloReply, helloFixture) where

import Data.ByteString (ByteString)
import Data.Text (Text)
import Ollama.Native.Contracts
  (ChatFinal, ChatInput, Model, Destination (ConfiguredServer), chatContent, chatInput, defaultChatOptions,
   finalMessage, mkModel, userMessage)
import Ollama.Native.Operations
  (PreparedSingle, interpretBody, prepareChat, singleResponse)

helloInput :: Model -> ChatInput
helloInput model = chatInput model [userMessage "Say hello"] defaultChatOptions

helloRequest :: Maybe (PreparedSingle ChatFinal)
helloRequest = do
  model <- mkModel "fixture"
  pure (prepareChat ConfiguredServer (helloInput model))

helloReply :: PreparedSingle ChatFinal -> Int -> ByteString -> Either String Text
helloReply prepared status bytes = do
  rule <- either (Left . show) Right (singleResponse prepared status)
  final <- either (Left . show) Right (interpretBody rule bytes)
  pure (chatContent (finalMessage final))

helloFixture :: ByteString
helloFixture = "{\"message\":{\"role\":\"assistant\",\"content\":\"Hello!\"},\"done\":true}"
