{-# LANGUAGE OverloadedStrings #-}

module QuickstartCheck (helloInput, helloRequest, helloReply, helloFixture,
                        SingleFailure (..), interpretSingle) where

import Data.ByteString (ByteString)
import Data.Text (Text)
import Ollama.Native.Contracts
  (ChatFinal, ChatInput, Destination (ConfiguredServer), Model, ProtocolError, UnexpectedStatus,
   chatContent, chatInput, defaultChatOptions, finalMessage, mkModel, userMessage)
import Ollama.Native.Operations
  (PreparedSingle, interpretBody, prepareChat, singleResponse)

helloInput :: Model -> ChatInput
helloInput model = chatInput model [userMessage "Say hello"] defaultChatOptions

helloRequest :: Maybe (PreparedSingle ChatFinal)
helloRequest = do
  model <- mkModel "fixture"
  pure (prepareChat ConfiguredServer (helloInput model))

data SingleFailure
  = StatusRejected UnexpectedStatus
  | BodyRejected ProtocolError
  deriving (Eq, Show)

interpretSingle :: PreparedSingle a -> Int -> ByteString -> Either SingleFailure a
interpretSingle prepared status bytes = do
  rule <- either (Left . StatusRejected) Right (singleResponse prepared status)
  either (Left . BodyRejected) Right (interpretBody rule bytes)

helloReply :: PreparedSingle ChatFinal -> Int -> ByteString -> Either SingleFailure Text
helloReply prepared status bytes =
  chatContent . finalMessage <$> interpretSingle prepared status bytes

helloFixture :: ByteString
helloFixture = "{\"message\":{\"role\":\"assistant\",\"content\":\"Hello!\"},\"done\":true}"
