module Main (main) where

import Control.Monad (unless)
import Data.Maybe (isNothing)
import System.Directory (canonicalizePath, findExecutable)
import System.Environment (getArgs, getEnv)
import System.Exit (die)
import System.FilePath (takeDirectory)
import System.Process (callProcess, readProcess)

main :: IO ()
main = getArgs >>= run
  where
    run ["record-policy"] = do
      ghc <- findExecutable "ghc" >>= maybe (die "GHC missing") canonicalizePath
      version <- lines <$> readProcess ghc ["--numeric-version"] ""
      unless (version == ["9.10.3"]) (die "Expected GHC 9.10.3 for import policy")
      envFile <- getEnv "GITHUB_ENV"
      appendFile envFile ("OLLAMA_VERIFY_POLICY_GHC_BIN=" ++ takeDirectory ghc ++ "\n")
    run ["ensure-icu"] = do
      missing <- isNothing <$> findExecutable "uconv"
      if missing then do
        callProcess "sudo" ["apt-get", "update"]
        callProcess "sudo" ["apt-get", "install", "-y", "--no-install-recommends", "icu-devtools"]
      else pure ()
    run _ = die "Usage: runghc tools/verification/SetupCI.hs record-policy|ensure-icu"
