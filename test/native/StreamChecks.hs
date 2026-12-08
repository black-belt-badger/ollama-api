module StreamChecks (StreamEnd (..), StreamError (..), interpretStream) where

import Data.ByteString (ByteString)
import qualified Data.ByteString.Char8 as Char8
import Data.Int (Int64)
import Data.Text (Text)
import Ollama.Native.Contracts (ProtocolError)
import Ollama.Native.Framing
import Ollama.Native.Operations (Record (..))

data StreamEnd = Completed Text (Maybe Int64) | CallerStopped
  deriving (Eq, Show)

data StreamError = ProtocolFailure ProtocolError | FramingFailure FrameError | PrematureEOF
  deriving (Eq, Show)

interpretStream :: PositiveByteCount
  -> (ByteString -> Either ProtocolError (Record part final))
  -> (part -> Text) -> (final -> StreamEnd)
  -> Bool -> [ByteString]
  -> ([Text], Either StreamError StreamEnd)
interpretStream policy decode describePart describeFinal stop = readChunks [] fresh
  where
    fresh = startFraming policy
    readChunks seen framer [] =
      maybe (end seen (Left PrematureEOF)) (record seen (\next -> end next (Left PrematureEOF))) (finishFraming framer)
    readChunks seen framer (chunk : chunks) = consume seen framer chunk chunks
    consume seen framer chunk chunks = case frameNext framer chunk of
      Left problem -> end seen (Left (FramingFailure problem))
      Right (NeedInput partial) -> readChunks seen partial chunks
      Right (Frame raw rest) -> record seen (\next -> consume next fresh rest chunks) raw
    record seen next raw
      | Char8.all (`elem` (" \t\r\n" :: String)) raw = next seen
      | otherwise = case decode raw of
          Left problem -> end seen (Left (ProtocolFailure problem))
          Right (Progress part)
            | stop -> end (describePart part : seen) (Right CallerStopped)
            | otherwise -> next (describePart part : seen)
          Right (Terminal final) ->
            end seen (Right (describeFinal final))
    end seen result = (reverse seen, result)
