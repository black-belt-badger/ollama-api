{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import qualified Data.Text.IO as Text
import Ollama.Native.Contracts
  (ProtocolError (MalformedResponse), UnexpectedStatus (UnexpectedStatus), chatContent, finalMessage)
import Ollama.Native.Framing (positiveByteCount)
import Ollama.Native.Operations (streamResponse)
import QuickstartCheck (SingleFailure (..), helloFixture, helloRequest, interpretSingle)
import StreamExample
  (StreamEvent (..), StreamFailure (PrematureEOF), chatProgressFixture, chatStreamRequest, readStream)
import System.Exit (die)
import System.IO (hFlush, stdout)

main :: IO ()
main = do
  prepared <- maybe (die "Invalid fixture model") pure helloRequest
  case interpretSingle prepared 200 helloFixture of
    Right final -> Text.putStrLn ("200 valid body: " <> chatContent (finalMessage final))
    Left failure -> die (show failure)

  case interpretSingle prepared 418 "not JSON" of
    Left (StatusRejected (UnexpectedStatus status)) ->
      putStrLn ("UnexpectedStatus: " ++ show status)
    _ -> die "Expected status rejection before decoding the body"

  case interpretSingle prepared 200 "not JSON" of
    Left (BodyRejected (MalformedResponse _)) -> putStrLn "200 invalid body: MalformedResponse"
    _ -> die "Expected the selected decoder to reject the invalid body"

  streaming <- maybe (die "Invalid fixture model") pure chatStreamRequest
  limit <- maybe (die "Invalid record limit") pure (positiveByteCount 128)
  decode <- either (die . show) pure (streamResponse streaming 200)
  -- The response delivers a complete progress record, followed by network EOF.
  case readStream limit decode [chatProgressFixture <> "\n"] of
    Next part next -> do
      Text.putStrLn ("Stream progress: " <> chatContent part)
      hFlush stdout
      case next of
        Failed PrematureEOF -> putStrLn "Stream ended: PrematureEOF"
        _ -> die "Expected premature EOF after the progress record"
    _ -> die "Expected a progress record"
