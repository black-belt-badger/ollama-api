{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Control.Monad (unless)
import Data.Aeson (Value, eitherDecodeStrict', withObject, (.:))
import Data.Aeson.Types (Parser, parseEither)
import qualified Data.ByteString.Char8 as BS
import System.Environment (lookupEnv)
import System.Exit (ExitCode(..), die)
import System.Process (readProcess)
import Verification.Quint

type Bytes = [Int]

-- phase, cursor, pending bytes, untouched suffix, frames, error, EOF residual
data Row = Row String Int Bytes Bytes [Bytes] Int [Bytes] deriving (Eq, Show)
data InputState = InputState Int [Bytes] Row deriving (Eq, Show)

parseTrace :: Value -> Parser [InputState]
parseTrace = withObject "trace" $ \trace -> do
  counterexample <- trace .: "counterexample"
  entries <- counterexample .: "state"
  traverse parseEntry entries
  where
    parseEntry :: (Int, Value) -> Parser InputState
    parseEntry (_, value) = withObject "state" (\obj -> obj .: "s" >>= parseState) value
    parseState = withObject "framing state" $ \s -> do
      out <- s .: "result"
      row <- Row <$> s .: "phase" <*> s .: "cursor" <*> s .: "pending" <*> s .: "suffix"
                 <*> out .: "frames" <*> out .: "error" <*> out .: "residual"
      InputState <$> s .: "cap" <*> s .: "chunks" <*> pure row

boundaryTrace :: Bool -> [InputState]
boundaryTrace faulty = InputState 1 [] (Row "build" 0 [] [] [] 0 []) :
  map (InputState 1 [[120], [], [10,10,13]]) (prefix ++ ending)
  where
    prefix = [ Row "read" 0 [] [] [] 0 []
             , Row "read" 1 [120] [] [] 0 []
             , Row "read" 2 [120] [] [] 0 [] ]
    ending
      | faulty = [Row "error" 3 [120] [] [] 1 []]
      | otherwise = [ Row "read" 3 [] [10,13] [[120]] 0 []
                    , Row "read" 3 [] [13] [[120],[]] 0 []
                    , Row "read" 3 [13] [] [[120],[]] 0 []
                    , Row "eof" 3 [13] [] [[120],[]] 0 [[13]] ]

check :: Model -> String -> [String] -> IO Result
check model step properties = do
  putStrLn ("Checking " ++ step ++ " against " ++ unwords properties)
  result <- runCheck model (Check "init" step properties ["-workers","1","-fp","0","-seed","154"])
  case coverage result of
    Just c | distinct c > 0 -> putStrLn $
      show (generated c) ++ " states generated, " ++ show (distinct c) ++
      " distinct states found, " ++ show (queued c) ++ " states left on queue."
    _ -> reject result
  pure result

reject :: Result -> IO a
reject result = die ("Unexpected TLC result (" ++ show (exitCode result) ++ ")\n" ++ BS.unpack (diagnostics result))

errors :: Result -> [BS.ByteString]
errors = filter ("Error:" `BS.isPrefixOf`) . BS.lines . diagnostics

witness :: Model -> String -> String -> [InputState] -> IO ()
witness model step property expected = do
  result <- check model step [property]
  unless (exitCode result == ExitFailure 12 && errors result ==
    [BS.pack ("Error: Invariant " ++ property ++ " is violated."), "Error: The behavior up to this point is:"]) $
    reject result
  bytes <- maybe (die ("Missing trace for " ++ step)) pure (traceJSON result)
  actual <- either (die . (("Invalid trace for " ++ step ++ ": ") ++)) pure
    (eitherDecodeStrict' bytes >>= parseEither parseTrace)
  unless (actual == expected) $
    die ("Unexpected boundary trace in " ++ step ++ "\nExpected " ++ show expected ++ "\nObserved " ++ show actual)
  putStrLn ("Expected violation of " ++ property ++ " (TLC exit 12)")
  mapM_ print actual

main :: IO ()
main = do
  revision <- takeWhile (/= '\n') <$> readProcess "git" ["rev-parse","HEAD"] ""
  dirty <- readProcess "git" ["status","--porcelain"] ""
  requested <- lookupEnv "EXPECTED_SHA"
  putStrLn ("Revision " ++ revision ++ if null dirty then "" else " (modified)")
  case requested of
    Just sha | sha /= revision || not (null dirty) -> die "The checkout does not match the requested clean revision"
    _ -> pure ()
  withCompiledModel "tools/framing/Framing.qnt" $ \model -> do
    result <- check model "step" ["oneFrame","budget","wholeInput"]
    unless (exitCode result == ExitSuccess && null (errors result) &&
      maybe False (\c -> distinct c == 61245 && queued c == 0) (coverage result) &&
      "Model checking completed. No error has been found." `BS.isInfixOf` diagnostics result) $
      reject result
    witness model "exampleStep" "noExample" (boundaryTrace False)
    witness model "faultyStep" "wholeInput" (boundaryTrace True)
  putStrLn "All framing checks passed"
