{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

-- | Verification of the pure public package and its installed distribution.
-- This is intentionally a tooling executable, not an ollama-api library module.
-- It is built with the policy compiler and uses Linux verification tools.
module Main (main) where

import qualified CMarkGFM as Markdown
import Control.Monad (foldM, forM, forM_, unless, when)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as BS8
import Data.Char (GeneralCategory (ConnectorPunctuation, DecimalNumber, LetterNumber),
                  generalCategory, isHexDigit, isLetter, isMark, isSpace, toLower)
import Data.Foldable (toList)
import Data.List (dropWhileEnd, isInfixOf, isPrefixOf, isSuffixOf, stripPrefix, tails)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import qualified Data.Text as Text
import qualified Data.Text.Encoding as Encoding
import qualified Distribution.InstalledPackageInfo as Cabal
import Distribution.PackageDescription (bugReports, packageDescription)
import Distribution.PackageDescription.Parsec (parseGenericPackageDescriptionMaybe)
import Distribution.Pretty (prettyShow)
import Distribution.Types.PackageId (pkgName, pkgVersion)
import Distribution.Types.PackageName (unPackageName)
import Distribution.Types.UnitId (UnitId, unUnitId)
import Distribution.Utils.ShortText (fromShortText)
import qualified DocumentationArchive as Docs
import DocLinks (decodePercent, isExternalLink, readUtf8, safeRelative)
import GHC.IO.Encoding (setFileSystemEncoding, setLocaleEncoding, utf8)
import ImportPolicy (checkImports)
import SourceArchiveFixtures (archiveFixtures)
import System.Directory
  ( canonicalizePath, copyFile, createDirectoryIfMissing, doesDirectoryExist, doesFileExist
  , listDirectory, pathIsSymbolicLink
  )
import System.Environment (getArgs)
import System.Exit (die)
import System.FilePath
  ( (</>), dropTrailingPathSeparator, makeRelative, normalise, takeDirectory
  , pathSeparator, takeExtension
  )
import System.Process (readProcess)
import System.Posix.Files (getSymbolicLinkStatus, isDirectory, isRegularFile)
import Text.HTML.TagSoup (Tag (TagOpen), parseTags)
import qualified Verification.Archive.Source as Source

packageVersion, packageName, cabalFile :: String
packageVersion = "0.1.3.0"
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
  , "Ollama.Internal.NativeModels", "Ollama.Internal.Timestamp"
  ])
moduleFile :: String -> FilePath
moduleFile modName = "src/" ++ map (\c -> if c == '.' then '/' else c) modName ++ ".hs"

libraryFiles, testFiles, exampleFiles, docs, diagrams, packageFiles, legacyFiles, libraryDeps :: Set.Set FilePath
libraryFiles = Set.map moduleFile (Set.union publicModules hiddenModules)
testFiles = Set.fromList
  [ "test/legacy/Spec.hs", legacySpec
  , "test/native/Spec.hs", "test/native/DiscoveryChecks.hs"
  , "test/native/EmbeddingsSpec.hs", "test/native/ExampleSpec.hs"
  , "test/native/FramingSpec.hs", "test/native/GenerateSpec.hs"
  , "test/native/InferenceSpec.hs", "test/native/LifecycleSpec.hs"
  , "test/native/ModelDiscoverySpec.hs", "test/native/NativeTestSupport.hs"
  , "test/native/ReadinessSpec.hs", "test/native/ServiceSpec.hs"
  , "test/native/StreamChecks.hs", "test/native/SystemOneSpec.hs"
  ]
exampleFiles = Set.fromList
  [ "examples/Offline.hs", "examples/EndpointRecipes.hs", "examples/ModuleExamples.hs"
  , "examples/QuickstartCheck.hs", "examples/Reader.hs", "examples/Recipe.hs"
  , "examples/StreamExample.hs", "examples/ollama-api-reader.cabal"
  ]
docs = Set.fromList
  [ "README.md", "CHANGELOG.md", "CONTRIBUTING.md", "SECURITY.md", "AGENTS.md"
  , "CLAUDE.md", "GEMINI.md", ".github/copilot-instructions.md"
  , "docs/README.md", "docs/user/README.md"
  , "docs/developer/architecture/ollama-server-compatibility.md", "docs/developer/architecture/README.md"
  , "docs/developer/architecture/coverage.md"
  , "docs/user/public-api-guide.md", "docs/user/cookbook.md"
  , ".agents/HARNESS.md", ".agents/workflow-v1.md", ".agents/agents/haskell-reviewer.md"
  , ".agents/skills/codex-haskell-api-review/SKILL.md", ".agents/skills/sync-project-state/SKILL.md"
  , "docs/developer/requirements/scrapbook.md"
  , "docs/developer/requirements/future.md"
  , ".agents/present.md", ".agents/past.md"
  ]
diagrams = Set.fromList
  [ "docs/developer/architecture/api-components.puml"
  , "docs/developer/architecture/api-components.svg"
  , "docs/developer/architecture/streaming-chat.puml"
  , "docs/developer/architecture/streaming-chat.svg"
  , "docs/developer/architecture/single-and-upload.puml"
  , "docs/developer/architecture/single-and-upload.svg"
  , "docs/developer/architecture/release-verification.puml"
  , "docs/developer/architecture/release-verification.svg"
  ]
packageFiles = Set.unions
  [ libraryFiles, testFiles, exampleFiles, docs, diagrams
  , Set.fromList ["LICENSE", "package.yaml", cabalFile]
  ]
legacyFiles = Set.insert legacySpec (Set.map moduleFile (Set.union legacyPublic legacyHidden))
libraryDeps = Set.fromList
  [ "aeson", "base", "base64-bytestring", "bytestring"
  , "network-uri", "scientific", "text", "text-iso8601", "time"
  , "unordered-containers"
  ]

legacySpec :: FilePath
legacySpec = "test/legacy/LegacySpec.hs"

require :: Bool -> String -> IO ()
require condition message = unless condition (die message)

showSet :: Set.Set String -> String
showSet = show . Set.toAscList

isRegular :: FilePath -> IO Bool
isRegular path = isRegularFile <$> getSymbolicLinkStatus path

manifest :: FilePath -> IO (Map.Map FilePath String)
manifest root = do
  contents <- readFile (root </> legacyManifest)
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
  symbolic <- pathIsSymbolicLink directory
  require (not symbolic) ("Symlink in package sources: " ++ directory)
  paths <- listDirectory directory
  children <- forM paths $ \name -> do
    let path = directory </> name
    childSymbolic <- pathIsSymbolicLink path
    require (not childSymbolic) ("Symlink in package sources: " ++ path)
    isDir <- doesDirectoryExist path
    if isDir
      then walkFiles root path
      else do
        valid <- isRegular path
        require valid ("Non-regular source file: " ++ path)
        pure (Set.singleton (normalizeFile (makeRelative root path)))
  pure (Set.unions children)

normalizeFile :: FilePath -> FilePath
normalizeFile = map (\c -> if c == pathSeparator then '/' else c)

sha256File :: FilePath -> IO String
sha256File path = do
  -- GNU sha256sum prefixes the digest with a backslash for escaped filenames.
  -- NUL-terminated output disables filename escaping.
  result <- readProcess "sha256sum" ["--zero", "--", path] ""
  let digest = takeWhile (/= ' ') result
  require (length digest == 64 && all isHexDigit digest) ("Invalid SHA-256 output: " ++ path)
  pure digest

checkSource :: FilePath -> IO ()
checkSource root = do
  let sourcePaths = Set.toList packageFiles ++ [legacyManifest]
  -- Regular files under a symlinked directory could sit outside the checkout.
  forM_ (Set.fromList (concatMap ancestors sourcePaths)) $ \dir -> do
    linked <- pathIsSymbolicLink (root </> dir)
    require (not linked) ("Symlink in package sources: " ++ root </> dir)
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
  checkImports (map (root </>) (Set.toAscList libraryFiles))
  putStrLn ("Verified current source inventory and " ++
            show (Set.size libraryFiles) ++ " library import policies")

-- Use Cabal's list to drive the staging copy. Check it against the audited
-- surface before copying, so a stale manifest or an extra path cannot enter it.
stageSource :: FilePath -> FilePath -> FilePath -> IO ()
stageSource root inventory stage = do
  paths <- map (\path -> maybe path id (stripPrefix "./" path)) . lines <$> readFile inventory
  let listed = Set.fromList paths
  require (length paths == Set.size listed) "Duplicate files in the Cabal source inventory"
  require (listed == packageFiles)
    ("Cabal source inventory differs from the checked package. Missing: "
      ++ showSet (packageFiles Set.\\ listed) ++ ", extra: " ++ showSet (listed Set.\\ packageFiles))
  forM_ paths $ \path -> do
    let dest = stage </> path
    createDirectoryIfMissing True (takeDirectory dest)
    copyFile (root </> path) dest

legacyManifest :: FilePath
legacyManifest = "tools/verification/legacy-0.1.2.0.sha256"

trim :: String -> String
trim = dropWhile isSpace . dropWhileEnd isSpace

ancestors :: FilePath -> [FilePath]
ancestors path = go (takeDirectory path)
  where
    go "." = []
    go parent
      | parent == path = []
      | otherwise = parent : go (takeDirectory parent)

archiveFiles, archiveDirectories :: Set.Set FilePath
archiveFiles = Set.map (packageName </>) packageFiles
archiveDirectories = Set.insert packageName
  (Set.fromList [packageName </> parent | name <- Set.toList packageFiles
                , parent <- ancestors name])

checkArchive :: FilePath -> FilePath -> FilePath -> IO ()
checkArchive root archive staging = do
  verified <- Source.againstSource Source.Ollama root packageName (Set.toList packageFiles) archive
  _ <- Source.stageArchive staging verified
  checkExtracted root staging

requireDirectory :: FilePath -> IO ()
requireDirectory path = do
  status <- getSymbolicLinkStatus path
  require (isDirectory status) ("Expected archive staging directory: " ++ path)

checkExtracted :: FilePath -> FilePath -> IO ()
checkExtracted root staging = do
  requireDirectory staging
  let walk directory = do
        names <- listDirectory (staging </> directory)
        paths <- forM names $ \name -> do
          let relative = directory </> name
              path = staging </> relative
          status <- getSymbolicLinkStatus path
          if Set.member relative archiveDirectories
            then do
              require (isDirectory status) ("Wrong extracted archive type: " ++ relative)
              children <- walk relative
              pure (Set.insert relative children)
            else do
              require (Set.member relative archiveFiles)
                ("Unexpected extracted archive entry: " ++ relative)
              require (isRegularFile status) ("Wrong extracted archive type: " ++ relative)
              pure (Set.singleton relative)
        pure (Set.unions paths)
  actual <- walk ""
  let missing = Set.difference (Set.union archiveFiles archiveDirectories) actual
  require (Set.null missing) ("Missing extracted archive entries: " ++ showSet missing)
  forM_ (Set.toAscList packageFiles) $ \name -> do
    contents <- BS.readFile (staging </> packageName </> name)
    expected <- BS.readFile (root </> name)
    require (contents == expected)
      ("Extracted archive contents differ from verified source: " ++ name)
  descriptorBytes <- BS.readFile (staging </> packageName </> cabalFile)
  descriptor <- maybe (die "Cannot parse the archived Cabal file") pure
    (parseGenericPackageDescriptionMaybe descriptorBytes)
  require (fromShortText (bugReports (packageDescription descriptor)) ==
           "https://github.com/black-belt-badger/ollama-api/issues")
    "The archived Cabal file must name the public issue tracker"
  putStrLn ("Verified the complete extracted sdist tree and " ++
            show (Set.size packageFiles) ++ " regular files")

afterMarker :: String -> String -> Maybe String
afterMarker needle haystack =
  case [rest | xs <- tails haystack, Just rest <- [stripPrefix needle xs]] of
    [] -> Nothing
    result : _ -> Just result

markdownNodes :: String -> [Markdown.Node]
markdownNodes = flatten . Markdown.commonmarkToNode [Markdown.optFootnotes]
  [Markdown.extTable, Markdown.extAutolink, Markdown.extStrikethrough, Markdown.extTaskList] . Text.pack
  where
    flatten node@(Markdown.Node _ _ children) = node : concatMap flatten children

markdownTargets :: String -> [String]
markdownTargets = concatMap targets . markdownNodes
  where
    targets (Markdown.Node _ node _) = case node of
      Markdown.LINK url _ -> [Text.unpack url]
      Markdown.HTML_INLINE html -> htmlTargets (Text.unpack html)
      Markdown.HTML_BLOCK html -> htmlTargets (Text.unpack html)
      _ -> []

htmlTargets :: String -> [String]
htmlTargets html =
  [href | TagOpen name attrs <- parseTags html, map toLower name == "a",
          Just href <- [lookup "href" [(map toLower key, value) | (key, value) <- attrs]]]

headingAnchors :: String -> Set.Set Text.Text
headingAnchors source = Map.keysSet (foldl' reserve Map.empty headings)
  where
    headings = [foldMap headingText children | Markdown.Node _ (Markdown.HEADING _) children <- markdownNodes source]
    headingText (Markdown.Node _ node children) = case node of
      Markdown.TEXT value -> value
      Markdown.CODE value -> value
      Markdown.IMAGE _ _ -> Text.empty
      Markdown.SOFTBREAK -> Text.singleton '\n'
      _ -> foldMap headingText children
    -- GitHub slugs use the visible heading text and avoid collisions with
    -- all earlier headings, including those with an authored numeric suffix.
    reserve :: Map.Map Text.Text Int -> Text.Text -> Map.Map Text.Text Int
    reserve used heading =
      let base = Text.map (\c -> if c == ' ' then '-' else c) $
            Text.filter anchorCharacter (Text.toLower (Text.strip heading))
          available n
            | Map.member candidate used = available (n + 1)
            | otherwise = (candidate, n)
            where candidate = if n == 0 then base else base <> Text.pack ('-' : show n)
          (anchor, index) = available (Map.findWithDefault 0 base used)
      in Map.insert base index (Map.insert anchor 0 used)
    anchorCharacter c = c == ' ' || c == '-' || isLetter c || isMark c ||
      generalCategory c `elem` [ConnectorPunctuation, DecimalNumber, LetterNumber]

readmeBase :: String
readmeBase = "https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/"

checkDocLinks :: FilePath -> IO ()
checkDocLinks root = do
  forM_ ["CLAUDE.md", "GEMINI.md"] $ \name -> do
    contents <- readUtf8 (root </> name)
    require (lines contents == ["@AGENTS.md"])
      ("Expected shared instruction import in " ++ name ++ ": @AGENTS.md")
  copilot <- readUtf8 (root </> ".github/copilot-instructions.md")
  require ("../AGENTS.md" `elem` markdownTargets copilot)
    "Expected shared instruction link in .github/copilot-instructions.md: ../AGENTS.md"
  let manual path = "docs/user" </> path
      readerLinks = Map.fromList
        [ ("README.md", map (readmeBase ++) [manual "README.md", manual "public-api-guide.md"])
        , (manual "README.md", ["public-api-guide.md#run-the-chat-example"])
        , (manual "public-api-guide.md", ["README.md", "cookbook.md#chat-and-generate",
                                        "../../examples/Reader.hs", "../../examples/ollama-api-reader.cabal"])
        , (manual "cookbook.md", ["../../examples/EndpointRecipes.hs"])
        ]
  forM_ (Set.toAscList docs) $ \name -> do
    source <- readUtf8 (root </> name)
    let targets = markdownTargets source
        images = [Text.unpack url | Markdown.Node _ (Markdown.IMAGE url _) _ <- markdownNodes source]
    forM_ (Map.findWithDefault [] name readerLinks) $ \link ->
      require (link `elem` targets) ("Missing Markdown reader link in " ++ name ++ ": " ++ link)
    forM_ (targets ++ images) $ \link -> do
      let (linkPath, fragmentRaw) = break (== '#') link
          (rawPath, _) = break (== '?') linkPath
      external <- isExternalLink rawPath
      case stripPrefix readmeBase rawPath of
        Just path | name == "README.md" -> checkLocalLink root name link path fragmentRaw
        _ -> unless external $ do
          checkLocalLink root name link rawPath fragmentRaw
          when (name == "README.md" && not (null rawPath)) $
            die ("Relative file link on Hackage: " ++ link)
  putStrLn "Verified relative links and instruction imports in shipped Markdown"

checkLocalLink :: FilePath -> FilePath -> String -> String -> String -> IO ()
checkLocalLink root name link rawPath fragmentRaw = do
  pathName <- decodePercent rawPath
  fragment <- decodePercent (drop 1 fragmentRaw)
  let source = root </> name
      target = if null pathName then source else takeDirectory source </> pathName
  exists <- doesFileExist target
  require exists ("Broken archive link in " ++ name ++ ": " ++ link)
  safe <- safeRelative root target
  require safe ("Broken archive link in " ++ name ++ ": " ++ link)
  when (takeExtension target == ".md" && not (null fragment)) $ do
    anchors <- headingAnchors <$> readUtf8 target
    require (Set.member (Text.pack fragment) anchors)
      ("Broken archive heading link in " ++ name ++ ": " ++ link)

checkHaddockLinks :: FilePath -> IO ()
checkHaddockLinks root = do
  -- Pin the commit containing the guide, cookbook and downstream example.
  let pin = "db7bf0a00f1b2786b93713418ea642089a40551e"
      base = "https://github.com/black-belt-badger/ollama-api/blob/" ++ pin ++ "/"
      guide = "public-api-guide.md"
      cookbook = "cookbook.md"
      stream = guide ++ "#display-the-same-answer-a-piece-at-a-time"
      quickstart = guide ++ "#run-the-chat-example"
      operations = modulePage "Ollama.Native.Operations"
      links name = Set.fromList . htmlTargets <$> readUtf8 (root </> name)
      check name hrefs targets = forM_ targets $ \target -> do
        let destination = "docs/user" </> target
            href = base ++ destination
            (path, fragment) = break (== '#') destination
        require (Set.member href hrefs) ("Missing Haddock reader link in " ++ name ++ ": " ++ href)
        checkLocalLink root name href path fragment
  forM_ [ (operations, [quickstart, cookbook, cookbook ++ "#chat-and-generate", stream])
        , (modulePage "Ollama.Native.Framing", [stream])
        ] $ \(name, targets) -> links name >>= \hrefs -> check name hrefs targets
  -- Hackage supplies its own package contents page. Cabal's Hackage-format
  -- archive contains the symbol index instead of a local index.html.
  hasContents <- doesFileExist (root </> "index.html")
  when hasContents $ do
    contentsLinks <- links "index.html"
    check "index.html" contentsLinks [quickstart]
    forM_ publicModules $ \name ->
      require (Set.member (modulePage name) contentsLinks) ("Missing Haddock index entry: " ++ name)
  symbolLinks <- links "doc-index-All.html"
  require (Set.member (operations ++ "#v:prepareChat") symbolLinks)
    "Missing Haddock symbol index link to prepareChat"
  putStrLn "Verified Haddock reader links and their shipped Markdown destinations"
  checkDocLinks root

modulePage :: String -> FilePath
modulePage name = map (\c -> if c == '.' then '-' else c) name ++ ".html"

withStagedHaddock :: (FilePath -> IO ()) -> FilePath -> FilePath -> IO ()
withStagedHaddock action archive staging = do
  let top = packageName ++ "-docs"
  verified <- Docs.documentationTree top archive
  _ <- Docs.stageArchive staging verified
  action (staging </> top)

-- Haddock assigns a type and its same-named constructor the same source
-- fragment. Keep existing inbound links on the declaration and retarget
-- the constructor's own link. Preserve all unrelated markup byte for byte.
repairSourceAnchors :: FilePath -> IO ()
repairSourceAnchors directory = do
  pages <- listDirectory directory
  forM_ pages $ \file -> when (takeExtension file == ".html") $ do
    let path = directory </> file
    original <- BS8.readFile path
    let repaired = BS8.concat (rewrite file Set.empty original)
    when (original /= repaired) (BS8.writeFile path repaired)
  where
    marker = "<span id=\""
    rewrite file seen input =
      case BS8.breakSubstring marker input of
        (before, rest) | BS8.null rest -> [before]
        (before, rest) ->
          let (key, suffix) = BS8.break (== '"') (BS8.drop (BS8.length marker) rest)
              link = "\"><span class=\"annot\"><a href=\"" <> BS8.pack file <> "#"
              (target, after)
                | Set.member key seen = (key <> "-constructor", redirect link key suffix)
                | otherwise = (key, suffix)
          in before : marker : target : rewrite file (Set.insert key seen) after
    redirect link key suffix =
      case BS8.stripPrefix (link <> key <> "\"") suffix of
        Just trailing -> link <> key <> "-constructor\"" <> trailing
        Nothing -> suffix

repairDocs :: FilePath -> IO ()
repairDocs root = do
  repairHaddockArchive root
  repairSourceAnchors (root </> "src")

-- Haddock 2.31 renders instance provenance as a module link even when only
-- the hyperlinked source page for the defining module is in the archive.
-- Change just the generated instance attribution, keeping the HTML intact.
repairHaddockArchive :: FilePath -> IO ()
repairHaddockArchive root = forM_ (Set.toAscList publicModules) $ \name -> do
  let page = root </> modulePage name
  html <- BS.readFile page
  let redirectLink content hidden =
        let prefix = "Defined in <a href=\""
            original = prefix <> BS8.pack (modulePage hidden) <> "\""
            source = "src/" ++ hidden ++ ".html"
        in if original `BS.isInfixOf` content
          then do
            exists <- doesFileExist (root </> source)
            require exists ("Missing hyperlinked Haddock source: " ++ source)
            putStrLn (modulePage name ++ ": " ++ modulePage hidden ++ " -> " ++ source ++
                      " (" ++ show (length (splitBytes original content) - 1) ++ " links)")
            pure (BS.intercalate (prefix <> BS8.pack source <> "\"") (splitBytes original content))
          else pure content
  redirected <- foldM redirectLink html (Set.toAscList hiddenModules)
  let repaired = repairInstanceAnchors redirected
  when (repaired /= html) (BS.writeFile page repaired)

splitBytes :: BS.ByteString -> BS.ByteString -> [BS.ByteString]
splitBytes delimiter input =
  let (prefix, rest) = BS.breakSubstring delimiter input
  in prefix : if BS.null rest then [] else splitBytes delimiter (BS.drop (BS.length delimiter) rest)

-- Haddock's generated method signatures use bare #v:method links without
-- defining those anchors. Give each signature a target scoped to its instance.
repairInstanceAnchors :: BS.ByteString -> BS.ByteString
repairInstanceAnchors html = case splitBytes details html of
  first : instances -> BS.intercalate details (first : map repair instances)
  [] -> html
  where
    details = "<details id=\"i:id:"
    method = "<p class=\"src\"><a href=\"#v:"
    repair instanceHTML =
      let (instanceId, _) = BS8.break (== '"') instanceHTML
          (body, rest) = BS.breakSubstring "</details>" instanceHTML
      in case splitBytes method body of
        first : methods -> first <> BS.concat (map (addAnchor instanceId) methods) <> rest
        [] -> instanceHTML
    addAnchor instanceId signature =
      let (name, suffix) = BS8.break (== '"') signature
          (declaration, rest) = BS.breakSubstring "</p>" suffix
          original = "\"#v:" <> name <> "\""
          anchor = "i:id:" <> instanceId <> ":v:" <> name
      in "<p class=\"src\" id=\"" <> anchor <> "\"><a href=\"#" <> anchor <>
         BS.intercalate ("\"#" <> anchor <> "\"") (splitBytes original declaration) <> rest

checkHaddockArchive :: FilePath -> IO ()
checkHaddockArchive directory = do
  let docRoot = dropTrailingPathSeparator (normalise directory)
  files <- walkFiles docRoot docRoot
  root <- canonicalizePath docRoot
  let pages = Set.filter ((== ".html") . takeExtension) files
  forM_ publicModules $ \name ->
    require (Set.member (modulePage name) pages) ("Missing Haddock module page: " ++ name)
  forM_ hiddenModules $ \name ->
    require (Set.notMember (modulePage name) pages) ("Unexpected internal Haddock module page: " ++ name)
  anchors <- forM (Map.fromSet id pages) $ \page -> do
    tags <- parseTags <$> readUtf8 (root </> page)
    pure (Set.fromList [value | TagOpen name attributes <- tags, (key, value) <- attributes,
      key == "id" || (name == "a" && key == "name")])
  broken <- fmap concat $ forM (Set.toAscList pages) $ \page -> do
    links <- htmlTargets <$> readUtf8 (root </> page)
    fmap concat $ forM (Set.toAscList (Set.fromList links)) $ \link -> do
      let (beforeFragment, fragmentRaw) = break (== '#') link
          (rawPath, _) = break (== '?') beforeFragment
          problem = "Broken Haddock archive link in " ++ page ++ ": " ++ link
      external <- isExternalLink rawPath
      if "file:" `isPrefixOf` map toLower rawPath
        then pure [problem]
        else if external || "/package/" `isPrefixOf` rawPath
          then pure []
          else do
            path <- decodePercent rawPath
            fragment <- decodePercent (drop 1 fragmentRaw)
            let target = root </> if null path then page else takeDirectory page </> path
            exists <- doesFileExist target
            safe <- safeRelative root target
            if not (exists && safe)
              then pure [problem]
              else do
                resolved <- makeRelative root <$> canonicalizePath target
                pure [problem | not (null fragment),
                  Just ids <- [Map.lookup resolved anchors], Set.notMember fragment ids]
  require (null broken) (unlines broken)
  putStrLn ("Verified file and fragment links in " ++ show (Set.size pages) ++ " Haddock archive pages")
  checkHaddockLinks root

-- ghc-pkg separates registrations with exact '---' lines. Cabal parses the
-- fields, including Haskell string escapes in quoted paths and module reexports.
parseRegistrations :: BS.ByteString -> IO [Cabal.InstalledPackageInfo]
parseRegistrations = mapM parse . filter (not . all (BS8.all isSpace)) . split . BS8.lines
  where
    split [] = []
    split rows =
      let (record, rest) = break (== BS8.pack "---") rows
      in record : split (drop 1 rest)
    parse rows = case Cabal.parseInstalledPackageInfo (BS8.unlines rows) of
      Left errors -> die ("Malformed GHC package registration: " ++ unlines (toList errors))
      Right (_, entry) -> pure entry

registrationName :: Cabal.InstalledPackageInfo -> String
registrationName = unPackageName . pkgName . Cabal.sourcePackageId

bannedDependency :: String -> Bool
bannedDependency name =
  lowered /= "network-uri" &&
  (any (`isPrefixOf` lowered) ["aws", "http", "tls", "network"] ||
   any (`isInfixOf` lowered) ["amazonka", "credential"] ||
   lowered `elem` ["process", "directory"])
  where lowered = map toLower name

checkRegistration :: FilePath -> FilePath -> IO ()
checkRegistration dump installRoot = do
  entries <- BS.readFile dump >>= parseRegistrations
  let packages = Map.fromList [(Cabal.installedUnitId entry, entry) | entry <- entries]
  require (Map.size packages == length entries && all (not . null . unUnitId) (Map.keys packages))
    "Missing or duplicate GHC package registration ID"
  forM_ entries $ \entry -> require (not (null (registrationName entry)))
    ("Missing registered package name: " ++ unUnitId (Cabal.installedUnitId entry))
  let candidates = filter ((== "ollama-api") . registrationName) entries
  library <- case candidates of
    [x] -> pure x
    _ -> die "Expected one registered ollama-api package"
  require (prettyShow (pkgVersion (Cabal.sourcePackageId library)) == packageVersion)
    "Unexpected installed version"
  let paths = Cabal.importDirs library
  require (not (null paths)) "Library was not installed by the external Stack project"
  forM_ paths $ \path -> do
    valid <- safeRelative installRoot path
    require valid "Library was not installed by the external Stack project"
  require (Set.fromList (map prettyShow (Cabal.exposedModules library)) == publicModules)
    "Unexpected exposed module inventory"
  require (Set.fromList (map prettyShow (Cabal.hiddenModules library)) == hiddenModules)
    "Unexpected hidden module inventory"
  let direct = Cabal.depends library
  require (Set.isSubsetOf (Set.fromList direct) (Map.keysSet packages))
    "Unregistered direct library dependency"
  require (Set.fromList [registrationName (packages Map.! unit) | unit <- direct] ==
           libraryDeps) "Unexpected direct library dependencies"
  checked <- checkTransitively packages Set.empty direct
  putStrLn ("Verified " ++ show (Set.size publicModules) ++ " exposed modules, " ++
            show (Set.size hiddenModules) ++ " hidden modules and " ++
            show (Set.size checked) ++ " runtime dependencies")

checkTransitively
  :: Map.Map UnitId Cabal.InstalledPackageInfo
  -> Set.Set UnitId -> [UnitId] -> IO (Set.Set UnitId)
checkTransitively _ seen [] = pure seen
checkTransitively packages seen (unit : rest)
  | Set.member unit seen = checkTransitively packages seen rest
  | otherwise =
      case Map.lookup unit packages of
        Nothing -> die ("Unregistered runtime dependency: " ++ unUnitId unit)
        Just entry -> do
          let name = registrationName entry
          require (not (bannedDependency name))
            ("Unexpected runtime dependency: " ++ map toLower name)
          checkTransitively packages (Set.insert unit seen)
            (Cabal.depends entry ++ rest)

checkQuickstart :: FilePath -> FilePath -> IO ()
checkQuickstart source output = do
  guide <- readUtf8 source
  after <- maybe (die "Public guide lacks a Haskell quickstart") pure
    (afterMarker "```haskell" guide)
  snippet <- maybe (die "Public guide quickstart is not closed") pure
    (fmap trim (takeBefore "```" after))
  BS.writeFile output (Encoding.encodeUtf8 (Text.pack (snippet ++ "\n")))

takeBefore :: String -> String -> Maybe String
takeBefore marker text =
  case [(take index text) | (index, suffix) <- zip [0..] (tails text),
         marker `isPrefixOf` suffix] of
    [] -> Nothing
    result : _ -> Just result

main :: IO ()
main = do
  -- GHC's default filesystem encoding follows LC_ALL; unlike Python's
  -- Unicode path handling, a C locale otherwise cannot canonicalize UTF-8
  -- import directories read from an explicitly UTF-8 ghc-pkg dump.
  setFileSystemEncoding utf8
  setLocaleEncoding utf8
  command <- getArgs
  case command of
    ["source", root] -> checkSource root
    ["stage-source", root, inventory, stage] -> stageSource root inventory stage
    "imports" : paths@(_ : _) -> checkImports paths
    ["archive", root, archive, staging] -> checkArchive root archive staging
    ["archive-fixtures"] -> archiveFixtures
    ["snapshot-archive", input, destination] -> Source.copyArchive Source.Ollama input destination
    ["extracted", root, staging] -> checkExtracted root staging
    ["doc-links", root] -> checkDocLinks root
    ["haddock-links", root] -> checkHaddockLinks root
    ["repair-hackage-docs", archive, staging] -> withStagedHaddock repairDocs archive staging
    ["check-hackage-docs-archive", archive, staging] -> withStagedHaddock checkHaddockArchive archive staging
    ["check-hackage-docs", root] -> checkHaddockArchive root
    ["registration", dump, installRoot] -> checkRegistration dump installRoot
    ["quickstart", source, output] -> checkQuickstart source output
    _ -> die "Usage: check-package source ROOT | stage-source ROOT CABAL-LIST STAGING | imports FILE... | snapshot-archive INPUT DESTINATION | archive ROOT TAR.GZ STAGING | archive-fixtures | extracted ROOT STAGING | doc-links ROOT | haddock-links DOC_ROOT | repair-hackage-docs TAR.GZ STAGING | check-hackage-docs-archive TAR.GZ STAGING | check-hackage-docs DOC_ROOT | registration GHC-PKG-DUMP INSTALL-ROOT | quickstart MARKDOWN OUTFILE"
