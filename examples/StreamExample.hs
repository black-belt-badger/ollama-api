{-# LANGUAGE OverloadedStrings #-}

module StreamExample
  ( StreamEvent (..), StreamFailure (..), readStream, collectStream
  , chatStreamRequest, chatChunks, chatProgressFixture, chatTerminalFixture
  ) where

import Data.ByteString (ByteString)
import qualified Data.ByteString as BS
import Ollama.Native.Contracts (ChatFinal, ChatPart, Destination (ConfiguredServer), ProtocolError, mkModel)
import Ollama.Native.Framing
  ( FrameError, FrameStep (..), PositiveByteCount
  , finishFraming, frameNext, startFraming
  )
import Ollama.Native.Operations (PreparedStream, Record (..), prepareChatStream)
import QuickstartCheck (helloInput)

data StreamFailure = FramingFailed FrameError | RecordFailed ProtocolError | PrematureEOF
  deriving (Eq, Show)

-- A caller can display a progress item before demanding the next event.
data StreamEvent part final
  = Next part (StreamEvent part final)
  | Complete final
  | Failed StreamFailure

readStream :: PositiveByteCount
  -> (ByteString -> Either ProtocolError (Record part final))
  -> [ByteString] -> StreamEvent part final
readStream limit decode = readChunks fresh
  where
    fresh = startFraming limit

    readChunks pending [] =
      case finishFraming pending of
        Just raw -> readRecord raw (Failed PrematureEOF)
        Nothing -> Failed PrematureEOF
    readChunks pending (chunk : chunks) = case frameNext pending chunk of
      Left problem -> Failed (FramingFailed problem)
      Right (NeedInput next) -> readChunks next chunks
      Right (Frame raw rest) -> readRecord raw (readChunks fresh (rest : chunks))

    readRecord raw continue
      | BS.all (\byte -> byte == 32 || byte == 9 || byte == 13) raw = continue
      | otherwise = case decode raw of
          Left problem -> Failed (RecordFailed problem)
          Right (Progress part) -> Next part continue
          Right (Terminal final) -> Complete final

-- Collect the finite offline fixture so the recipe can check its result.
collectStream :: StreamEvent part final -> Either StreamFailure ([part], final)
collectStream = go []
  where
    go parts (Next part next) = go (part : parts) next
    go parts (Complete final) = Right (reverse parts, final)
    go _ (Failed problem) = Left problem

chatStreamRequest :: Maybe (PreparedStream ChatPart ChatFinal)
chatStreamRequest = prepareChatStream ConfiguredServer . helloInput <$> mkModel "fixture"

chatProgressFixture, chatTerminalFixture :: ByteString
chatProgressFixture = "{\"message\":{\"role\":\"assistant\",\"content\":\"Hel\"},\"done\":false}"
chatTerminalFixture =
  "{\"message\":{\"role\":\"assistant\",\"content\":\"lo!\"},\"done\":true,\"eval_count\":2}"

chatChunks :: [ByteString]
chatChunks =
  [ BS.take 24 chatProgressFixture
  , BS.drop 24 chatProgressFixture <> "\n\r\n" <> chatTerminalFixture <> "\n"
  ]
