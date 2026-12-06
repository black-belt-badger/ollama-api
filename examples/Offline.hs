module Main (main) where

import Control.Monad (forM_)
import qualified Data.Text.IO as Text
import EndpointRecipes (endpointRecipes)
import ModuleExamples (moduleRecipes)
import Ollama.Native.Contracts (chatContent, finalMessage)
import Ollama.Native.Framing (positiveByteCount)
import Ollama.Native.Operations (streamRequest, streamResponse)
import Recipe (Recipe, checked, require, showRequest)
import StreamExample (StreamEvent (..), chatChunks, chatStreamRequest, readStream)
import System.Environment (getArgs)
import System.Exit (die)
import System.IO (hFlush, stdout)

main :: IO ()
main = do
  args <- getArgs
  case args of
    [] -> runNamed "prepareChat"
    ["list"] -> mapM_ (putStrLn . fst) recipes
    ["stream"] -> displayChat
    ["all"] -> mapM_ run recipes
    names -> forM_ names runNamed
  where
    recipes = endpointRecipes ++ moduleRecipes
    runNamed name = case lookup name recipes of
      Nothing -> die ("Unknown recipe " ++ show name ++ ". Run with list to see the choices.")
      Just recipe -> run (name, recipe)

run :: Recipe -> IO ()
run (name, recipe) = do
  putStrLn ("\n" ++ name)
  either (die . ((name ++ ": ") ++)) (mapM_ putStrLn) recipe

displayChat :: IO ()
displayChat = do
  (request, events) <- either die pure $ do
    prepared <- require "model name" chatStreamRequest
    limit <- require "positive frame limit" (positiveByteCount 128)
    decode <- checked "HTTP status" (streamResponse prepared 200)
    pure (streamRequest prepared, readStream limit decode chatChunks)
  mapM_ putStrLn (showRequest request)
  display events
  where
    display (Next part next) = do
      Text.putStr (chatContent part)
      hFlush stdout
      display next
    display (Complete final) = Text.putStrLn (chatContent (finalMessage final))
    display (Failed problem) = die (show problem)
