{-# LANGUAGE CApiFFI #-}
{-# LANGUAGE ScopedTypeVariables #-}

-- | Verification of the pure public package and its installed distribution.
-- This is intentionally a tooling executable, not an ollama-api library module.
-- It uses the policy GHC's bundled libraries and Linux verification tools.
module Main (main) where

import Control.Exception (SomeException, throwIO, try)
import Control.Monad (forM, forM_, unless, when)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as BS8
import Data.Char (digitToInt, isAlphaNum, isAscii, isHexDigit, isSpace, toLower)
import Data.Foldable (toList)
import Data.List (dropWhileEnd, isInfixOf, isPrefixOf, isSuffixOf, stripPrefix, tails)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import qualified Data.Text as Text
import qualified Data.Text.Encoding as Encoding
import qualified Distribution.InstalledPackageInfo as Cabal
import Distribution.Pretty (prettyShow)
import Distribution.Types.PackageId (pkgName, pkgVersion)
import Distribution.Types.PackageName (unPackageName)
import Distribution.Types.UnitId (UnitId, unUnitId)
import Foreign.C.String (CString, withCString)
import Foreign.C.Types (CInt (..))
import Foreign.Marshal.Alloc (allocaBytes)
import Foreign.Ptr (Ptr)
import GHC.IO.Encoding (setFileSystemEncoding, setLocaleEncoding, utf8)
import System.Directory
  ( canonicalizePath, doesDirectoryExist, doesFileExist, findExecutable, getCurrentDirectory
  , listDirectory, pathIsSymbolicLink
  )
import System.Environment (getArgs)
import System.Exit (ExitCode (..), die)
import System.FilePath
  ( (</>), isAbsolute, makeRelative, splitDirectories, takeDirectory
  , pathSeparator, takeExtension
  )
import System.IO (Handle, hClose, hPutStr, stderr)
import System.Process
  ( CreateProcess (..), StdStream (..), callProcess, createProcess, proc
  , readProcess, readProcessWithExitCode, waitForProcess
  )
import System.Posix.Files (getSymbolicLinkStatus, isDirectory, isRegularFile)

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

libraryFiles, testFiles, exampleFiles, docs, packageFiles, legacyFiles, libraryDeps :: Set.Set FilePath
libraryFiles = Set.map moduleFile (Set.union publicModules hiddenModules)
testFiles = Set.fromList
  [ "test/legacy/Spec.hs", legacySpec
  , "test/native/Spec.hs", "test/native/NativeSpec.hs"
  , "test/native/DiscoveryChecks.hs", "test/native/ExampleSpec.hs"
  ]
exampleFiles = Set.fromList
  [ "examples/Offline.hs", "examples/EndpointRecipes.hs", "examples/ModuleExamples.hs"
  , "examples/QuickstartCheck.hs", "examples/Recipe.hs", "examples/StreamExample.hs"
  ]
docs = Set.fromList
  [ "README.md", "CHANGELOG.md", "CONTRIBUTING.md", "SECURITY.md"
  , "docs/native-coverage.md", "docs/prepared-operations.md"
  , "docs/public-api-guide.md", "docs/cookbook.md", "docs/public-surface-recommendations.md"
  ]
packageFiles = Set.unions
  [ libraryFiles, testFiles, exampleFiles, docs
  , Set.fromList ["LICENSE", "package.yaml", cabalFile]
  ]
legacyFiles = Set.insert legacySpec (Set.map moduleFile (Set.union legacyPublic legacyHidden))
libraryDeps = Set.fromList
  [ "aeson", "base", "base64-bytestring", "bytestring"
  , "network-uri", "scientific", "text", "time"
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
  -- A symlinked docs directory can contain individually regular files; do
  -- not allow the source archive to follow that directory outside checkout.
  forM_ ["docs", "ci"] $ \dir -> do
    linked <- pathIsSymbolicLink (root </> dir)
    require (not linked) ("Symlink in package sources: " ++ root </> dir)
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
  compiler <- findExecutable "ghc" >>= maybe (die "GHC is required for the library import policy") pure
  libDir <- trim <$> readProcess compiler ["--print-libdir"] ""
  script <- canonicalizePath checker
  (result, printed, diagnostic) <- readProcessWithExitCode "runghc"
    (["-f", compiler, "-package=ghc", "-Wall", "-Wcompat", "-Werror",
      script, libDir] ++ paths) ""
  putStr printed
  hPutStr stderr diagnostic
  require (result == ExitSuccess) "Library import policy failed"

trim :: String -> String
trim = dropWhile isSpace . dropWhileEnd isSpace

ancestors :: FilePath -> [FilePath]
ancestors path = go (takeDirectory path)
  where
    go "." = []
    go parent
      | parent == path = []
      | otherwise = parent : go (takeDirectory parent)

-- Examine the raw typeflag and unmodified raw member name from each
-- 512-byte TAR header. GNU tar's verbose listing may conceal a leading
-- space or render a sparse file (type S) as regular, so its text must not
-- serve as the trusted member inventory. Only basic regular files and
-- directories are permitted; reject PAX/GNU sparse/link/device extensions.
-- Bound streaming gzip decompression to avoid whole-archive allocations.
rawArchiveEntries :: FilePath -> IO [(Char, FilePath)]
rawArchiveEntries archive = do
  (_, output, _, process) <- createProcess
    (proc "gzip" ["-cd", "--", archive]) { std_out = CreatePipe }
  handle <- maybe (die "Cannot read decompressed TAR headers") pure output
  inspected <- try (scanRawTar handle 0 0 0 []) ::
    IO (Either SomeException [(Char, FilePath)])
  hClose handle
  result <- waitForProcess process
  case inspected of
    Left exception -> throwIO exception
    Right members -> do
      require (result == ExitSuccess) "Decompression failed while validating TAR headers"
      pure members

scanRawTar
  :: Handle -> Int -> Int -> Integer -> [(Char, FilePath)]
  -> IO [(Char, FilePath)]
scanRawTar handle count endBlocks total members = do
  header <- BS.hGet handle 512
  if BS.null header
    then do
      require (count > 0 && endBlocks >= 2)
        "TAR archive missing two end-of-archive zero blocks"
      pure (reverse members)
    else do
      require (BS.length header == 512) "Truncated TAR header block"
      let nextTotal = total + 512
      require (nextTotal <= 32 * 1024 * 1024) "Oversized TAR archive"
      if BS.all (== 0) header
        then scanRawTar handle count (endBlocks + 1) nextTotal members
        else do
          require (endBlocks == 0) "Unexpected member after TAR end-of-archive marker"
          require (count < 128) "Too many TAR archive members"
          let kind = BS.index header 156
          require (kind == 0 || kind == 48 || kind == 53)
            ("Unexpected TAR member typeflag: " ++ show kind)
          name <- rawTarMemberName header
          size <- tarMemberSize (BS.take 12 (BS.drop 124 header))
          require (size <= 16 * 1024 * 1024) "Oversized TAR member"
          when (kind == 53) $ require (size == 0) "TAR directory has data"
          let padded = div (size + 511) 512 * 512
              normalizedName = if kind == 53 then dropWhileEnd (== '/') name else name
              entryType = if kind == 53 then 'd' else '-'
          require (nextTotal + padded <= 32 * 1024 * 1024) "Oversized TAR archive"
          skipTarBytes handle padded
          scanRawTar handle (count + 1) 0 (nextTotal + padded)
            ((entryType, normalizedName) : members)

rawTarMemberName :: BS.ByteString -> IO FilePath
rawTarMemberName header = do
  let name = BS.takeWhile (/= 0) (BS.take 100 header)
      ustarMagic = BS.take 6 (BS.drop 257 header) == BS8.pack "ustar\0"
      prefix = BS.takeWhile (/= 0) (BS.take 155 (BS.drop 345 header))
  require (not (BS.null name)) "Empty TAR member name"
  -- Every permitted path in this source manifest fits within the 100-byte
  -- name field. A POSIX USTAR prefix could otherwise hide an extra pathname.
  when ustarMagic $ require (BS.null prefix) "Unexpected TAR path prefix"
  require (BS.all (\byte -> byte >= 32 && byte <= 126) name)
    "Unexpected non-ASCII/control TAR member name"
  pure (BS8.unpack name)

tarMemberSize :: BS.ByteString -> IO Integer
tarMemberSize raw = do
  let (digits, padding) = span (\c -> c >= '0' && c <= '7')
        (dropWhile (== ' ') (BS8.unpack raw))
  -- Accept space or zero padding before the digits and require a terminator.
  -- NUL and space after the digit run are padding only.
  require (not (null digits) && not (null padding) &&
           all (\c -> c == '\0' || c == ' ') padding)
    "Invalid TAR octal member size"
  pure (foldl (\acc ch -> 8 * acc + toInteger (digitToInt ch)) 0 digits)

skipTarBytes :: Handle -> Integer -> IO ()
skipTarBytes _ 0 = pure ()
skipTarBytes handle remaining = do
  bytes <- BS.hGet handle (fromIntegral (min remaining 65536))
  require (not (BS.null bytes)) "Truncated TAR member payload"
  skipTarBytes handle (remaining - fromIntegral (BS.length bytes))

archiveFiles, archiveDirectories :: Set.Set FilePath
archiveFiles = Set.map (packageName </>) packageFiles
archiveDirectories = Set.insert packageName
  (Set.fromList [packageName </> parent | name <- Set.toList packageFiles
                , parent <- ancestors name])

checkArchive :: FilePath -> FilePath -> FilePath -> IO ()
checkArchive root archive staging = do
  members <- rawArchiveEntries archive
  let names = map snd members
  require (length names == Set.size (Set.fromList names))
    "Duplicate archive member"
  forM_ members $ \(kind, name) ->
    if kind == 'd'
      then require (Set.member name archiveDirectories)
             ("Unexpected archive directory: " ++ name)
      else require (kind == '-' && Set.member name archiveFiles)
             ("Unexpected archive member or type: " ++ name)
  let actualFiles = Set.fromList [name | (kind, name) <- members, kind == '-']
  require (actualFiles == archiveFiles)
    ("Missing archive files: " ++ showSet (Set.difference archiveFiles actualFiles))
  requireDirectory staging
  entries <- listDirectory staging
  require (null entries) ("Expected empty archive staging directory: " ++ staging)
  callProcess "tar" ["-xzf", archive, "-C", staging, "--no-same-owner", "--no-same-permissions"]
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
  putStrLn ("Verified the complete extracted sdist tree and " ++
            show (Set.size packageFiles) ++ " regular files")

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

readUtf8 :: FilePath -> IO String
readUtf8 file = do
  bytes <- BS.readFile file
  case Encoding.decodeUtf8' bytes of
    Left _ -> die ("Invalid UTF-8 in file: " ++ file)
    Right contents -> pure (Text.unpack contents)

-- Use the platform IPv6 parser without DNS or a network connection.
foreign import capi unsafe "arpa/inet.h value AF_INET6" afInet6 :: CInt
foreign import capi unsafe "arpa/inet.h inet_pton"
  inetPton :: CInt -> CString -> Ptr () -> IO CInt

validLiteral :: String -> IO Bool
validLiteral ('v' : rest) =
  let (version, suffix) = span isHexDigit rest
  in pure (not (null version) && case suffix of
    '.' : _ : _ -> True
    _ -> False)
validLiteral address = do
  let (ip, zone) = break (== '%') address
      validZone = null zone || (length zone > 1 && '%' `notElem` drop 1 zone)
  if not validZone || '\0' `elem` address
    then pure False
    else withCString ip $ \input -> allocaBytes 16 $ \output ->
      (== 1) <$> inetPton afInet6 input output

isExternalLink :: String -> IO Bool
isExternalLink target =
  case stripPrefix "//" target of
    Just authority -> validAuthority False authority
    Nothing ->
      case span schemeChar target of
        (scheme@(first : _), ':' : rest)
          | asciiLetter first ->
              case stripPrefix "//" rest of
                Just authority -> do
                  when (map toLower scheme `elem` ["http", "https"]) $ do
                    let name = takeWhile (\c -> c `notElem` "/?#") authority
                        hostPort = reverse (takeWhile (/= '@') (reverse name))
                    require (not (null (takeWhile (/= ':') hostPort)))
                      "Missing HTTP host in Markdown link"
                  validAuthority True authority
                Nothing -> do
                  require (map toLower scheme `notElem` ["http", "https"])
                    "Missing HTTP host in Markdown link"
                  pure True
        _ -> pure False
  where
    -- The old URL parser rejects malformed bracketed authorities; they must
    -- not be silently classified as external and omitted from link checking.
    validAuthority hasScheme uri = do
      let authority = takeWhile (\c -> c /= '/' && c /= '?' && c /= '#') uri
          host = reverse (takeWhile (/= '@') (reverse authority))
          urlDelimiters = filter (`elem` ("/?#@:[]" :: String))
      when (any (not . isAscii) authority) $ do
        normalized <- readProcess "uconv" ["-f", "UTF-8", "-t", "UTF-8", "-x", "Any-NFKC"] authority
        require (urlDelimiters normalized == urlDelimiters authority)
          "Unicode normalization introduces a delimiter in Markdown link authority"
      if null authority
        then pure hasScheme
        else if any (\c -> isSpace c || c < '!' || c == '\DEL') authority
          then pure False
          else validHost host
    validHost ('[' : rest) =
      case break (== ']') rest of
        (address, ']' : port) | null port || ":" `isPrefixOf` port -> do
          valid <- validLiteral address
          require (valid && not (any (\c -> c == '[' || c == ']') port))
            "Invalid bracketed host in Markdown link"
          pure True
        _ -> die "Invalid bracketed host in Markdown link"
    validHost host = pure (not (null host) &&
      not (any (\c -> c == '[' || c == ']') host))
    asciiLetter c = ('A' <= c && c <= 'Z') || ('a' <= c && c <= 'z')
    asciiDigit c = '0' <= c && c <= '9'
    schemeChar c = asciiLetter c || asciiDigit c || elem c "+.-"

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
    contents <- readUtf8 source
    forM_ (markdownTargets contents) $ \link -> do
      let (linkPath, fragmentRaw) = break (== '#') link
          (rawPath, _) = break (== '?') linkPath
      external <- isExternalLink rawPath
      unless external $ do
        pathName <- decodePercent rawPath
        fragment <- decodePercent (drop 1 fragmentRaw)
        let target = if null pathName then source else takeDirectory source </> pathName
        exists <- doesFileExist target
        require exists ("Broken archive link in " ++ name ++ ": " ++ link)
        safe <- safeRelative root target
        require safe ("Broken archive link in " ++ name ++ ": " ++ link)
        when (takeExtension target == ".md" && not (null fragment)) $ do
          markdown <- readUtf8 target
          let heads = [drop (length hashes + 1) line
                      | line <- lines markdown
                      , let hashes = takeWhile (== '#') line
                      , not (null hashes) && length hashes <= 6
                      , length line > length hashes && line !! length hashes == ' ']
          require (fragment `elem` map slug heads)
            ("Broken archive heading link in " ++ name ++ ": " ++ link)
  putStrLn "Verified relative links in shipped Markdown"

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
    "imports" : paths@(_ : _) -> do
      here <- getCurrentDirectory
      checkImports (here </> "ci/check-imports.hs") paths
    ["archive", root, archive, staging] -> checkArchive root archive staging
    ["extracted", root, staging] -> checkExtracted root staging
    ["doc-links", root] -> checkDocLinks root
    ["registration", dump, installRoot] -> checkRegistration dump installRoot
    ["quickstart", source, output] -> checkQuickstart source output
    _ -> die "Usage: CheckPackage.hs source ROOT | imports FILE... | archive ROOT TAR.GZ STAGING | extracted ROOT STAGING | doc-links ROOT | registration GHC-PKG-DUMP INSTALL-ROOT | quickstart MARKDOWN OUTFILE"
