{-# LANGUAGE ScopedTypeVariables #-}

-- | Verification of the pure public package and its installed distribution.
-- This is intentionally a tooling executable, not an ollama-api library module.
-- It needs only GHC's globally bundled libraries plus GNU tar/sha256sum,
-- both already required by the existing Linux release verification harness.
module Main (main) where

import Control.Exception (finally)
import Control.Monad (forM, forM_, unless, when)
import qualified Data.ByteString as BS
import Data.Char (digitToInt, isAlphaNum, isHexDigit, isSpace, toLower)
import Data.List (dropWhileEnd, isInfixOf, isPrefixOf, isSuffixOf, stripPrefix, tails)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import qualified Data.Text as Text
import qualified Data.Text.Encoding as Encoding
import System.Directory
  ( canonicalizePath, doesDirectoryExist, doesFileExist, findExecutable, getCurrentDirectory
  , getTemporaryDirectory, listDirectory, pathIsSymbolicLink, removeFile
  )
import System.Environment (getArgs)
import System.Exit (ExitCode (..), die)
import System.FilePath
  ( (</>), isAbsolute, makeRelative, splitDirectories, takeDirectory
  , takeExtension
  )
import System.IO (hClose, hIsClosed, openBinaryTempFile)
import System.Process
  ( CreateProcess (..), StdStream (..), callProcess, createProcess
  , proc, readProcess, waitForProcess
  )

packageVersion, packageName, cabalFile :: String
packageVersion = "0.1.2.0"
packageName = "ollama-api-" ++ packageVersion
cabalFile = "ollama-api.cabal"

legacyPublic, legacyHidden, publicModules, hiddenModules :: Set.Set String
legacyPublic = Set.fromList
  [ "Ollama." ++ x
  | x <- words
      "Account BlobDigest Chat Delete Embed Endpoint Generate GenerationFields \
      \Image JSON Model Models Native Reply SystemOne Web"
  ]
legacyHidden = Set.fromList
  [ "Ollama.Internal.CheckedJSON", "Ollama.Internal.ExactJSON"
  , "Ollama.Internal.JSONEndpoint"
  ]
publicModules = Set.union legacyPublic (Set.fromList
  [ "Ollama.Native.Contracts", "Ollama.Native.Framing", "Ollama.Native.Operations" ])
hiddenModules = Set.union legacyHidden (Set.fromList
  [ "Ollama.Internal.NativeDecision", "Ollama.Internal.NativeInference"
  , "Ollama.Internal.NativeModels"
  ])
moduleFile :: String -> FilePath
moduleFile modName = "src/" ++ map (\c -> if c == '.' then '/' else c) modName ++ ".hs"

libraryFiles, testFiles, docs, packageFiles, legacyFiles, libraryDeps :: Set.Set FilePath
libraryFiles = Set.map moduleFile (Set.union publicModules hiddenModules)
testFiles = Set.fromList ["test/Spec.hs", "test/NativeSpec.hs", "test/DiscoveryChecks.hs"]
docs = Set.fromList
  [ "README.md", "CHANGELOG.md", "CONTRIBUTING.md", "SECURITY.md"
  , "docs/native-coverage.md", "docs/prepared-operations.md"
  , "docs/public-api-guide.md"
  ]
packageFiles = Set.unions
  [ libraryFiles, testFiles, docs
  , Set.fromList ["LICENSE", "package.yaml", cabalFile, "examples/Offline.hs"]
  ]
legacyFiles = Set.insert "test/Spec.hs" (Set.map moduleFile (Set.union legacyPublic legacyHidden))
libraryDeps = Set.fromList
  [ "aeson", "base", "base64-bytestring", "bytestring"
  , "network-uri", "scientific", "text", "time"
  ]

require :: Bool -> String -> IO ()
require condition message = unless condition (die message)

showSet :: Set.Set String -> String
showSet = show . Set.toAscList

isRegular :: FilePath -> IO Bool
isRegular path = do
  file <- doesFileExist path
  link <- pathIsSymbolicLink path
  pure (file && not link)

manifest :: FilePath -> IO (Map.Map FilePath String)
manifest root = do
  contents <- readFile (root </> "ci/legacy-0.1.2.0.sha256")
  pairs <- forM (lines contents) $ \line -> do
    let (digest, suffix) = span (/= ' ') line
    require (length digest == 64 && all isHexDigit digest &&
             "  " `isPrefixOf` suffix) "Malformed compatibility baseline entry"
    let path = drop 2 suffix
    require (not (null path) && not ('\0' `elem` path))
      "Malformed compatibility baseline path"
    pure (path, digest)
  let result = Map.fromList pairs
  require (length pairs == Map.size result) "Duplicate compatibility baseline entry"
  pure result

walkFiles :: FilePath -> FilePath -> IO (Set.Set FilePath)
walkFiles root directory = do
  paths <- listDirectory directory
  children <- forM paths $ \name -> do
    let path = directory </> name
    symbolic <- pathIsSymbolicLink path
    require (not symbolic) ("Symlink in package sources: " ++ path)
    isDir <- doesDirectoryExist path
    if isDir
      then walkFiles root path
      else do
        valid <- doesFileExist path
        require valid ("Non-regular source file: " ++ path)
        pure (Set.singleton (normalizeFile (makeRelative root path)))
  pure (Set.unions children)

normalizeFile :: FilePath -> FilePath
normalizeFile = map (\c -> if c == '\\' then '/' else c)

sha256File :: FilePath -> IO String
sha256File path = do
  result <- readProcess "sha256sum" ["--", path] ""
  let digest = takeWhile (/= ' ') result
  require (length digest == 64 && all isHexDigit digest) ("Invalid SHA-256 output: " ++ path)
  pure digest

checkSource :: FilePath -> IO ()
checkSource root = do
  reviewed <- manifest root
  require (Map.keysSet reviewed == legacyFiles) "Unexpected compatibility baseline inventory"
  rootItems <- listDirectory root
  require (Set.fromList (filter (".cabal" `isSuffixOf`) rootItems) ==
           Set.singleton cabalFile) "Expected one Cabal package"
  forM_ ["src", "test", "examples"] $ \dir -> do
    actual <- walkFiles root (root </> dir)
    let expected = Set.filter ((dir ++ "/") `isPrefixOf`) packageFiles
    require (actual == expected)
      ("Unexpected source file inventory in " ++ dir ++ ": " ++ showSet actual)
  forM_ (Set.toList (Set.union packageFiles
                     (Set.fromList ["stack.yaml", "stack.yaml.lock"]))) $ \path -> do
    present <- isRegular (root </> path)
    require present ("Expected regular file: " ++ path)
  forM_ (Map.toAscList reviewed) $ \(path, checksum) -> do
    actual <- sha256File (root </> path)
    require (actual == checksum) ("Legacy compatibility baseline mismatch: " ++ path)
  putStrLn ("Verified " ++ show (Set.size legacyFiles) ++
            " legacy files against the public compatibility baseline")
  checkImports (root </> "ci/check-imports.hs")
    (map (root </>) (Set.toAscList libraryFiles))
  putStrLn ("Verified current source inventory and " ++
            show (Set.size libraryFiles) ++ " library import policies")

checkImports :: FilePath -> [FilePath] -> IO ()
checkImports checker paths = do
  libDir <- trim <$> readProcess "ghc" ["--print-libdir"] ""
  script <- canonicalizePath checker
  compiler <- findExecutable "ghc" >>= maybe (die "GHC is required for the library import policy") pure
  callProcess "runghc"
    (["-f", compiler, "-package=ghc", "-Wall", "-Wcompat", "-Werror",
      script, libDir] ++ paths)

trim :: String -> String
trim = dropWhile isSpace . dropWhileEnd isSpace

ancestors :: FilePath -> [FilePath]
ancestors path = go (takeDirectory path)
  where
    go "." = []
    go parent
      | parent == path = []
      | otherwise = parent : go (takeDirectory parent)

-- tar -tvzf produces an explicit type character for each member.
-- Names with whitespace cannot belong to this checked archive inventory.
archiveEntries :: FilePath -> IO [(Char, FilePath)]
archiveEntries archive = do
  listing <- readProcess "tar" ["-tvzf", archive] ""
  forM (lines listing) $ \line -> do
    let columns = words line
    require (length columns >= 6) ("Malformed tar member listing: " ++ line)
    let kind = case line of
          code : _ -> code
          [] -> '?'
        rawName = last columns
    require (not (null rawName)) ("Empty tar member: " ++ line)
    pure (kind, dropWhileEnd (== '/') rawName)

archiveMemberBytes :: FilePath -> FilePath -> IO BS.ByteString
archiveMemberBytes archive member = do
  temporary <- getTemporaryDirectory
  (path, handle) <- openBinaryTempFile temporary "ollama-package-archive-member."
  let cleanup = do
        closed <- hIsClosed handle
        unless closed (hClose handle)
        removeFile path
  (do
      (_, _, _, process) <- createProcess
        (proc "tar" ["-xOzf", archive, member]) { std_out = UseHandle handle }
      result <- waitForProcess process
      hClose handle
      require (result == ExitSuccess) ("Failed to inspect archive member: " ++ member)
      BS.readFile path
    ) `finally` cleanup

checkArchive :: FilePath -> FilePath -> IO ()
checkArchive root archive = do
  members <- archiveEntries archive
  let allowedFiles = Set.map (\name -> packageName ++ "/" ++ name) packageFiles
      allowedDirs = Set.insert packageName
        (Set.fromList [packageName </> parent | name <- Set.toList packageFiles
                      , parent <- ancestors name])
      names = map snd members
  require (length names == Set.size (Set.fromList names))
    "Duplicate archive member"
  forM_ members $ \(kind, name) ->
    if kind == 'd'
      then require (Set.member name allowedDirs)
             ("Unexpected archive directory: " ++ name)
      else require (kind == '-' && Set.member name allowedFiles)
             ("Unexpected archive member or type: " ++ name)
  let actualFiles = Set.fromList [name | (kind, name) <- members, kind == '-']
  require (actualFiles == allowedFiles)
    ("Missing archive files: " ++ showSet (Set.difference allowedFiles actualFiles))
  forM_ (Set.toAscList packageFiles) $ \name -> do
    contents <- archiveMemberBytes archive (packageName ++ "/" ++ name)
    expected <- BS.readFile (root </> name)
    require (contents == expected)
      ("Archive contents differ from verified source: " ++ name)
  putStrLn ("Verified " ++ show (Set.size packageFiles) ++ " regular sdist files")

afterMarker :: String -> String -> Maybe String
afterMarker needle haystack =
  case [rest | xs <- tails haystack, Just rest <- [stripPrefix needle xs]] of
    [] -> Nothing
    result : _ -> Just result

markdownTargets :: String -> [String]
markdownTargets [] = []
markdownTargets source@(_:rest) =
  case stripPrefix "](" source of
    Just after ->
      let (target, remaining) = break (== ')') after
      in if not (null remaining) && not (null target) &&
            all (\x -> not (isSpace x) && x /= '(' && x /= ')') target
           then target : markdownTargets (drop 1 remaining)
           else markdownTargets rest
    Nothing -> markdownTargets rest

decodePercent :: String -> IO String
decodePercent source =
  case Encoding.decodeUtf8' (BS.pack (bytes source)) of
    Left _ -> die "Invalid UTF-8 percent encoding in Markdown link"
    Right decoded -> pure (Text.unpack decoded)
  where
    bytes [] = []
    bytes ('%' : first : second : rest)
      | isHexDigit first && isHexDigit second =
          fromIntegral (16 * digitToInt first + digitToInt second) : bytes rest
    bytes (x : xs) =
      BS.unpack (Encoding.encodeUtf8 (Text.singleton x)) ++ bytes xs

slug :: String -> String
slug = map (\c -> if c == ' ' then '-' else c) .
  filter (\c -> isAlphaNum c || c == '_' || c == ' ' || c == '-') . map toLower

safeRelative :: FilePath -> FilePath -> IO Bool
safeRelative root target = do
  rootC <- canonicalizePath root
  targetC <- canonicalizePath target
  let relative = makeRelative rootC targetC
  pure (not (isAbsolute relative) && not (".." `elem` splitDirectories relative))

checkDocLinks :: FilePath -> IO ()
checkDocLinks root = do
  forM_ (Set.toAscList docs) $ \name -> do
    let source = root </> name
    contents <- readFile source
    forM_ (markdownTargets contents) $ \link -> do
      let (linkPath, fragmentRaw) = break (== '#') link
          (rawPath, _) = break (== '?') linkPath
          external = "://" `isInfixOf` rawPath || "mailto:" `isPrefixOf` rawPath
      unless external $ do
        pathName <- decodePercent rawPath
        fragment <- decodePercent (drop 1 fragmentRaw)
        let target = if null pathName then source else takeDirectory source </> pathName
        exists <- doesFileExist target
        require exists ("Broken archive link in " ++ name ++ ": " ++ link)
        safe <- safeRelative root target
        require safe ("Broken archive link in " ++ name ++ ": " ++ link)
        when (takeExtension target == ".md" && not (null fragment)) $ do
          markdown <- readFile target
          let heads = [drop (length hashes + 1) line
                      | line <- lines markdown
                      , let hashes = takeWhile (== '#') line
                      , not (null hashes) && length hashes <= 6
                      , length line > length hashes && line !! length hashes == ' ']
          require (fragment `elem` map slug heads)
            ("Broken archive heading link in " ++ name ++ ": " ++ link)
  putStrLn "Verified relative links in shipped Markdown"

-- ghc-pkg dump uses folded field lines separated by an exact '---' line.
paragraphs :: [String] -> [[String]]
paragraphs [] = []
paragraphs xs =
  let (prefix, rest) = break (== "---") xs
  in prefix : case rest of
       [] -> []
       _ : remainder -> paragraphs remainder

parseParagraph :: [String] -> IO (Map.Map String String)
parseParagraph rows = go Nothing Map.empty rows
  where
    go _ fields [] = pure fields
    go lastKey fields (line : rest)
      | null line = go lastKey fields rest
      | case line of
          c : _ -> isSpace c
          [] -> False =
          case lastKey of
            Nothing -> die "Invalid GHC package field continuation"
            Just key -> go lastKey
              (Map.adjust (\value -> trim (value ++ " " ++ trim line)) key fields) rest
      | otherwise =
          case break (== ':') line of
            (key, ':' : value) | not (null key) ->
              go (Just key) (Map.insert key (trim value) fields) rest
            _ -> die ("Malformed GHC package field: " ++ line)

getField :: String -> Map.Map String String -> String
getField key = Map.findWithDefault "" key

-- Interpret the quoted path format used by ghc-pkg (like Python shlex.split).
shellWords :: String -> Either String [String]
shellWords = go [] [] False Nothing
  where
    emit done curr started = if started then reverse curr : done else done
    go done curr started quote [] =
      case quote of
        Just _ -> Left "Unterminated shell-quoted import directory"
        Nothing -> Right (reverse (emit done curr started))
    go done curr started quote (c : rest) =
      case quote of
        Nothing
          | isSpace c -> go (emit done curr started) [] False Nothing rest
          | c == '\'' || c == '"' -> go done curr True (Just c) rest
          | c == '\\' -> case rest of
              [] -> Left "Trailing shell escape"
              x : xs -> go done (x : curr) True Nothing xs
          | otherwise -> go done (c : curr) True Nothing rest
        Just '\''
          | c == '\'' -> go done curr started Nothing rest
          | otherwise -> go done (c : curr) True quote rest
        Just '"'
          | c == '"' -> go done curr started Nothing rest
          | c == '\\' -> case rest of
              [] -> Left "Trailing double-quoted escape"
              x : xs -> go done (x : curr) True quote xs
          | otherwise -> go done (c : curr) True quote rest
        _ -> Left "Invalid shell quote state"

bannedDependency :: String -> Bool
bannedDependency name =
  name /= "network-uri" &&
  (any (\prefix -> prefix `isPrefixOf` lowered)
    ["aws", "amazonka", "http", "tls", "network", "credential"] ||
   lowered `elem` ["process", "directory"])
  where lowered = map toLower name

checkRegistration :: FilePath -> FilePath -> IO ()
checkRegistration dump installRoot = do
  allRows <- lines <$> readFile dump
  parsed <- mapM parseParagraph (paragraphs allRows)
  let entries = filter (not . Map.null) parsed
      packages = Map.fromList [(getField "id" fields, fields) | fields <- entries]
  require (Map.size packages == length entries && not (Map.member "" packages))
    "Missing or duplicate GHC package registration ID"
  let candidates = filter ((== "ollama-api") . getField "name") entries
  library <- case candidates of
    [x] -> pure x
    _ -> die "Expected one registered ollama-api package"
  require (getField "version" library == packageVersion) "Unexpected installed version"
  paths <- either die pure (shellWords (getField "import-dirs" library))
  require (not (null paths)) "Library was not installed by the external Stack project"
  forM_ paths $ \path -> do
    valid <- safeRelative installRoot path
    require valid "Library was not installed by the external Stack project"
  require (Set.fromList (words (getField "exposed-modules" library)) == publicModules)
    "Unexpected exposed module inventory"
  require (Set.fromList (words (getField "hidden-modules" library)) == hiddenModules)
    "Unexpected hidden module inventory"
  let direct = words (getField "depends" library)
  require (Set.isSubsetOf (Set.fromList direct) (Map.keysSet packages))
    "Unregistered direct library dependency"
  require (Set.fromList [getField "name" (packages Map.! unit) | unit <- direct] ==
           libraryDeps) "Unexpected direct library dependencies"
  checked <- checkTransitively packages Set.empty direct
  putStrLn ("Verified " ++ show (Set.size publicModules) ++ " exposed modules, " ++
            show (Set.size hiddenModules) ++ " hidden modules and " ++
            show (Set.size checked) ++ " runtime dependencies")

checkTransitively
  :: Map.Map String (Map.Map String String)
  -> Set.Set String -> [String] -> IO (Set.Set String)
checkTransitively _ seen [] = pure seen
checkTransitively packages seen (unit : rest)
  | Set.member unit seen = checkTransitively packages seen rest
  | otherwise =
      case Map.lookup unit packages of
        Nothing -> die ("Unregistered runtime dependency: " ++ unit)
        Just fields -> do
          let name = getField "name" fields
          require (not (bannedDependency name))
            ("Unexpected runtime dependency: " ++ map toLower name)
          checkTransitively packages (Set.insert unit seen)
            (words (getField "depends" fields) ++ rest)

checkQuickstart :: FilePath -> FilePath -> IO ()
checkQuickstart source output = do
  guide <- readFile source
  after <- maybe (die "Public guide lacks a Haskell quickstart") pure
    (afterMarker "```haskell" guide)
  snippet <- maybe (die "Public guide quickstart is not closed") pure
    (fmap trim (takeBefore "```" after))
  require ("module QuickstartCheck" `isInfixOf` snippet)
    "Quickstart lacks its module header"
  writeFile output (snippet ++ "\n")

takeBefore :: String -> String -> Maybe String
takeBefore marker text =
  case [(take index text) | (index, suffix) <- zip [0..] (tails text),
         marker `isPrefixOf` suffix] of
    [] -> Nothing
    result : _ -> Just result

main :: IO ()
main = do
  command <- getArgs
  case command of
    ["source", root] -> checkSource root
    "imports" : paths@(_ : _) -> do
      here <- getCurrentDirectory
      checkImports (here </> "ci/check-imports.hs") paths
    ["archive", root, archive] -> checkArchive root archive
    ["doc-links", root] -> checkDocLinks root
    ["registration", dump, installRoot] -> checkRegistration dump installRoot
    ["quickstart", source, output] -> checkQuickstart source output
    _ -> die "Usage: CheckPackage.hs source ROOT | imports FILE... | archive ROOT TAR.GZ | doc-links ROOT | registration GHC-PKG-DUMP INSTALL-ROOT | quickstart MARKDOWN OUTFILE"
