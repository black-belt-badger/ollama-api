module Main (main) where

import Control.Exception (bracket, bracket_)
import Control.Monad (forM_, unless, when)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as B8
import Data.Char (isSpace)
import Data.List (intercalate, isInfixOf, isPrefixOf, isSuffixOf, stripPrefix)
import Data.Maybe (fromMaybe)
import System.Directory
import System.Environment
import System.Exit
import System.FilePath
import System.IO
import System.Posix.Temp (mkdtemp)
import System.Process
import Text.Printf (printf)

package :: String
package = "ollama-api-0.1.2.0"

stackFlags, strict, tests :: [String]
stackFlags = ["--system-ghc","--no-install-ghc","--lock-file","error-on-write"]
strict = ["--ghc-options=-Wall -Wcompat -Werror"]
tests = ["test","--run-tests","--rerun-tests","--ta","--seed=9124"] ++ strict

stack :: [String] -> IO ()
stack = callProcess "stack" . (stackFlags ++)

output :: FilePath -> [String] -> IO String
output cmd args = reverse . dropWhile (== '\n') . reverse <$> readProcess cmd args ""

require :: Bool -> String -> IO ()
require ok msg = unless ok (die msg)

withVar :: String -> String -> IO a -> IO a
withVar name value action = do
  old <- lookupEnv name
  bracket_ (setEnv name value) (maybe (unsetEnv name) (setEnv name) old) action

expectFailure :: FilePath -> [String] -> FilePath -> [String] -> IO ()
expectFailure logFile diagnostics cmd args = do
  (code,out,err) <- readProcessWithExitCode cmd args ""
  let logText = out ++ err
  writeFile logFile logText
  require (code /= ExitSuccess && all (\s -> isInfixOf s logText) diagnostics)
    (unlines ["Expected failure: " ++ unwords (cmd:args), show diagnostics, logText])

copyTree :: FilePath -> FilePath -> IO ()
copyTree src dst = callProcess "cp" ["-R","--",src,dst]

redirect :: FilePath -> [String] -> FilePath -> IO ()
redirect cmd args dest = withBinaryFile dest WriteMode $ \h -> do
  (_,_,_,p) <- createProcess (proc cmd args){std_out=UseHandle h}
  waitForProcess p >>= \code -> require (code == ExitSuccess) (cmd ++ " failed")

setting :: String -> IO (Maybe String)
setting key = do
  value <- lookupEnv key
  pure $ if value == Just "" then Nothing else value

main :: IO ()
main = do
  root <- getCurrentDirectory
  bin <- takeDirectory <$> getExecutablePath
  let checker = bin </> "check-package"
      manual = bin </> "generate-manual"
  args <- getArgs
  case args of
    [] -> verifyRelease root checker manual "9.10.3"
    [v] | validVersion v -> verifyRelease root checker manual v
    ["--archive-fixtures"] -> callProcess checker ["archive-fixtures"]
    ["--help"] -> putStrLn usage
    _ -> hPutStrLn stderr usage >> exitWith (ExitFailure 2)
  where
    usage = "Usage: tools/verify-release [GHC_VERSION | --archive-fixtures]"
    validVersion v = length parts == 3 && intercalate "." parts == v && all (all digit) parts
      where parts = words [if c == '.' then ' ' else c | c <- v]
            digit c = c >= '0' && c <= '9'

verifyRelease :: FilePath -> FilePath -> FilePath -> String -> IO ()
verifyRelease root checker manual compiler = do
  let primary = compiler == "9.10.3"
      project = root </> if primary then "stack.yaml" else "packaging/stack" </> compiler <.> "yaml"
  locked <- and <$> mapM doesFileExist [project,project ++ ".lock"]
  unless locked (hPutStrLn stderr ("No locked Stack project for GHC " ++ compiler) >> exitWith (ExitFailure 2))
  forM_ [("stack","3.11.1"),("cabal","3.16.1.0"),("ghc",compiler)] $ \(cmd,v) ->
    output cmd ["--numeric-version"] >>= \actual -> require (actual == v) ("Expected " ++ cmd ++ " " ++ v ++ ", found " ++ actual)
  findExecutable "uconv" >>= maybe (die "ICU uconv is required") (const (pure ()))
  expected <- lookupEnv "EXPECTED_SHA"
  revision <- output "git" ["rev-parse","HEAD"]
  forM_ expected $ \sha -> do
    require (revision == sha) ("Expected Git revision " ++ sha ++ ", found " ++ revision)
    dirty <- output "git" ["status","--porcelain"]
    require (null dirty) "Exact revision verification requires a clean checkout"
  putStrLn ("Verifying Ollama API " ++ revision ++ " with GHC " ++ compiler)
  callProcess manual [root, "--check"]
  path <- getEnv "PATH"
  policyBin <- setting "OLLAMA_VERIFY_POLICY_GHC_BIN"
  let policyPath = maybe path (\d -> d ++ [searchPathSeparator] ++ path) policyBin
  config <- lines <$> readFile project
  let (settings,footer) = splitAt (length config - 2) config
  require (footer == ["packages:", if primary then "  - ." else "  - ../.."]) "Unexpected locked Stack project layout"
  supplied <- traverse canonicalizePath =<< setting "OLLAMA_VERIFY_SDIST"
  temp <- getTemporaryDirectory
  runner <- setting "RUNNER_TEMP"
  parent <- fromMaybe (fromMaybe temp runner) <$> setting "OLLAMA_VERIFY_TMPDIR"
  absolute <- canonicalizePath parent
  retained <- traverse canonicalizePath =<< setting "OLLAMA_VERIFY_ARTIFACTS"
  let cleanup = maybe removePathForcibly (const (const (pure ()))) retained
  bracket (mkdtemp (fromMaybe absolute retained </> "ollama-api.verify.")) cleanup $ \work ->
    withVar "TMPDIR" work $ do
      putStrLn ("Verification files in " ++ work)
      let check = callProcess checker
      withVar "PATH" policyPath $ do
        output "ghc" ["--numeric-version"] >>= \v -> require (v == "9.10.3") "Wrong policy compiler"
        check ["source",root]
        importFixtures checker work
      let stage = work </> "staging"
          cabalDist = work </> "cabal-sdist"
      mapM_ (createDirectoryIfMissing True) [stage, cabalDist]
      forM_ (words "LICENSE package.yaml README.md CHANGELOG.md CONTRIBUTING.md SECURITY.md AGENTS.md CLAUDE.md GEMINI.md src test examples") $ \f -> copyTree f (stage </> f)
      forM_ [ "docs/README.md", "docs/user-manual/README.md", "docs/user-manual/README.html"
            , "docs/user-manual/native-coverage.md", "docs/user-manual/prepared-operations.md"
            , "docs/user-manual/public-api-guide.md", "docs/user-manual/cookbook.md"
            , "docs/user-manual/native-coverage.html", "docs/user-manual/prepared-operations.html"
            , "docs/user-manual/public-api-guide.html", "docs/user-manual/cookbook.html"
            , "docs/requirements/README.md", "docs/requirements/architecture/README.md"
            , "docs/requirements/architecture/public-surface-recommendations.md"
            , ".agents/memory/current-state.md", ".agents/memory/events.md", ".github/copilot-instructions.md" ] $ \f -> do
        createDirectoryIfMissing True (takeDirectory (stage </> f))
        copyFile f (stage </> f)
      let configure dir pkgs = do
            writeFile (dir </> "stack.yaml") (unlines (settings ++ ["packages:"] ++ map ("  - " ++) pkgs))
            copyFile (project ++ ".lock") (dir </> "stack.yaml.lock")
      configure stage ["."]
      withCurrentDirectory stage $ do
        stack ["sdist","--tar-dir",work]
        callProcess "cabal" ["sdist","--output-directory=" ++ cabalDist]
      callProcess "cmp" ["ollama-api.cabal",stage </> "ollama-api.cabal"]
      let backslash = work </> "source\\with-backslash"
      copyTree stage backslash
      let manifest = "tools/verification/legacy-0.1.2.0.sha256"
      createDirectoryIfMissing True (takeDirectory (backslash </> manifest))
      copyFile manifest (backslash </> manifest)
      withVar "PATH" policyPath (check ["source",backslash])
      check ["archive-fixtures"]
      let candidates = [("stack", work </> package <.> "tar.gz"),
                        ("cabal", cabalDist </> package <.> "tar.gz")]
      stack (["--stack-yaml",project] ++ tests ++ ["ollama-api"])
      forM_ (candidates ++ [("supplied", archive) | archive <- maybe [] pure supplied]) $ \(label, input) -> do
        let archives = work </> label
            external = archives </> "external"
            archive = archives </> package <.> "tar.gz"
        createDirectoryIfMissing True external
        copyFile input archive
        check ["archive",root,archive,external]
        callProcess "sha256sum" ["--",archive]
        let extracted = external </> package
        when (label == "stack") $ do
          packageArchiveFixtures checker root work archive external
          manualFixtures manual root archives extracted
        callProcess manual [root, "--check", extracted]
        linkFixtures checker archives extracted
        withCurrentDirectory external $ do
          configure "." [package,"consumer"]
          consumerChecks checker manual root archives
      putStrLn ("Verified both archive consumers at Git revision " ++ revision)

importFixtures :: FilePath -> FilePath -> IO ()
importFixtures checker work = do
  let args f = ["imports","tools/verification/fixtures/imports" </> f <.> "hs"]
  callProcess checker (args "PureLayout")
  forM_ [("SameLineClock","import GHC.Clock: module is outside the pure import allowlist"),
         ("CommentedConcurrent","import Control.Concurrent: module is outside the pure import allowlist"),
         ("PreludeReadLn","import Prelude: name is outside the pure import allowlist: readLn"),
         ("HidingPrelude","import Prelude: expected an explicit import list"),
         ("ExternalWildcard","import Prelude: name is outside the pure import allowlist: Maybe(..)")] $ \(f,msg) ->
    expectFailure (work </> f <.> "log") [msg] checker (args f)

packageArchiveFixtures :: FilePath -> FilePath -> FilePath -> FilePath -> FilePath -> IO ()
packageArchiveFixtures checker root work archive fresh = do
  let tar = work </> "fixture.tar"
      bad = work </> "invalid-size.tar.gz"
      dest = work </> "invalid-extraction"
  redirect "gzip" ["-cd","--",archive] tar
  createDirectory dest
  withBinaryFile tar ReadMode (\h -> BS.hGet h 512) >>= \header ->
    forM_ ["00000 00000\0","00000\0\&00000 ","\0\&0000000000\0","000000000000",'\x80':"0000000000\0"] $ \field -> do
      let blank = BS.take 124 header <> B8.pack field <> BS.take 12 (BS.drop 136 header)
                  <> B8.replicate 8 ' ' <> BS.drop 156 header
          checksum = sum (map fromIntegral (BS.unpack blank)) :: Int
          patched = BS.take 148 blank <> B8.pack (printf "%06o\0 " checksum) <> BS.drop 156 blank
      require (BS.length patched == 512) "Bad fixture header length"
      withBinaryFile tar ReadWriteMode (\h -> BS.hPut h patched)
      redirect "gzip" ["-c","--",tar] bad
      expectFailure (work </> "invalid-size.log") ["Invalid TAR octal member size"] checker ["archive",root,bad,dest]
  listDirectory dest >>= \entries -> require (null entries) "Rejected archive left extracted files"
  let extraDirectory = package </> "docs/user-manual/extra"
      cases = [("sibling","Unexpected extracted archive entry: extra",\t -> writeFile (t </> "extra") ""),
               ("directory","Unexpected extracted archive entry: " ++ extraDirectory,\t -> createDirectory (t </> extraDirectory)),
               ("missing","Missing extracted archive entries:",\t -> removeFile (t </> package </> "LICENSE")),
               ("changed","Extracted archive contents differ from verified source: LICENSE",\t -> appendFile (t </> package </> "LICENSE") "\n"),
               ("wrong-type","Wrong extracted archive type: " ++ package ++ "/LICENSE",\t -> do
                  let f = t </> package </> "LICENSE"
                  removeFile f
                  createFileLink (fresh </> package </> "LICENSE") f)]
  forM_ cases $ \(name,msg,change) -> do
    let tree = work </> ("extracted-" ++ name)
    copyTree fresh tree
    change tree
    expectFailure (work </> name <.> "log") [msg] checker ["extracted",root,tree]

linkFixtures :: FilePath -> FilePath -> FilePath -> IO ()
linkFixtures checker work source = do
  let check dir = ["doc-links",dir]
      tree = work </> "link-fixture"
      readme = tree </> "README.md"
  callProcess checker (check source)
  copyTree source tree
  appendFile readme "\n[Unicode](https://bücher.example/guide) [IPv6](https://[::1]/guide) [File](file:///usr/share/doc/)\n"
  callProcess checker (check tree)
  forM_ [("https://[a:b]/guide","Invalid bracketed host"),("http://","Missing HTTP host"),
         ("https://","Missing HTTP host"),("HTTPS:///guide","Missing HTTP host"),("https://:443/path","Missing HTTP host"),
         ("https://example／other/guide","Unicode normalization introduces a delimiter"),("//example℀other/guide","Unicode normalization introduces a delimiter"),
         ("missing.md","Broken archive link"),("README.md#missing-heading","Broken archive heading link")] $ \(url,msg) -> do
    copyFile (source </> "README.md") readme
    appendFile readme ("\n[Invalid link](" ++ url ++ ")\n")
    expectFailure (work </> "invalid-link.log") [msg] checker (check tree)
  copyFile (source </> "README.md") readme
  writeFile (tree </> "GEMINI.md") "@missing.md\n"
  expectFailure (work </> "invalid-instruction-import.log")
    ["Expected shared instruction import in GEMINI.md"] checker (check tree)
  copyFile (source </> "GEMINI.md") (tree </> "GEMINI.md")
  writeFile (tree </> ".github/copilot-instructions.md") "[Instructions](../README.md)\n"
  expectFailure (work </> "invalid-instruction-link.log")
    ["Expected shared instruction link in .github/copilot-instructions.md"] checker (check tree)

manualFixtures :: FilePath -> FilePath -> FilePath -> FilePath -> IO ()
manualFixtures manual root work source = do
  let tree = work </> "manual-fixture"
      template = "tools/docs/manual.html"
      pages = tree </> "docs/user-manual"
      guide = pages </> "public-api-guide.md"
      cookbook = pages </> "cookbook.md"
      check = [root, "--check", tree]
  copyTree source tree
  createDirectoryIfMissing True (takeDirectory (tree </> template))
  copyFile (root </> template) (tree </> template)
  writeFile (pages </> "file[1].txt") "local file"
  appendFile cookbook "\n<span id=\"part[1]\"></span>\n"
  appendFile guide (unlines
    [ ""
    , "[Cross-page](./cookbook.md?tag[]=x&next=[y]#part[1])"
    , "[Encoded fragment](cookbook.md#part%5B1%5D)"
    , "[Bracket path](file[1].txt?tag[]=x)"
    , "[Encoded path](file%5B1%5D.txt)"
    , "[External](https://[::1]/file[1]?tag[]=x#part[1])"
    ])
  expectFailure (work </> "manual-stale.log") ["Regenerate", "public-api-guide.html"] manual check
  callProcess manual [tree]
  callProcess manual check
  html <- readFile (pages </> "public-api-guide.html")
  forM_ ["./cookbook.html?tag[]=x&amp;next=[y]#part[1]", "cookbook.html#part%5B1%5D",
         "file[1].txt?tag[]=x", "file%5B1%5D.txt", "https://[::1]/file[1]?tag[]=x#part[1]"] $ \href ->
    require (("href=\"" ++ href ++ "\"") `isInfixOf` html) ("Changed browser URL: " ++ href)
  appendFile guide "\n[Missing anchor](cookbook.md?tag[]=x#missing[1])\n"
  callProcess manual [tree]
  expectFailure (work </> "manual-anchor.log") ["Broken rendered manual heading link", "#missing[1]"] manual check
  removeFile (pages </> "file[1].txt")
  -- Restore the anchor link so a broken target must fail on its own.
  copyFile (source </> "docs/user-manual/public-api-guide.md") guide
  appendFile guide "\n[Missing path](file[1].txt?tag[]=x)\n"
  callProcess manual [tree]
  expectFailure (work </> "manual-path.log") ["Broken rendered manual link", "file[1].txt?tag[]=x"] manual check

consumerChecks :: FilePath -> FilePath -> FilePath -> FilePath -> IO ()
consumerChecks checker manual root work = do
  (code,out,err) <- withCurrentDirectory package (readProcessWithExitCode "cabal" ["check"] "")
  require (code == ExitSuccess && lines (out ++ err) == ["No errors or warnings could be found in the package."]) (out ++ err)
  mapM_ createDirectory ["consumer","probes","example-build"]
  let consumer f = root </> "packaging/consumer" </> f
      example f = package </> "examples" </> f
      ghcArgs = ["exec","ghc","--"]
      visibility = ["-hide-all-packages","-Wall","-Wcompat","-Werror"]
      packages = concatMap (\p -> ["-package",p])
  copyFile (consumer "Main.hs") "consumer/Main.hs"
  copyFile (package </> "test/native/DiscoveryChecks.hs") "consumer/DiscoveryChecks.hs"
  copyFile (consumer "consumer.cabal.in") "consumer/ollama-api-consumer.cabal"
  stack (tests ++ ["ollama-api","ollama-api-consumer"])
  stack ["exec","ollama-api-consumer"]
  let binary = "example-build/ollama-offline"
  stack (ghcArgs ++ ["--make","-i","-i" ++ example ""] ++ visibility ++ packages ["base","aeson","bytestring","text",package]
         ++ ["-outputdir","example-build","-o",binary,example "Offline.hs"])
  callProcess binary ["all"]
  display <- lines <$> output binary ["stream"]
  require (take 1 (reverse display) == ["Hello!"]) "Unexpected streamed example output"
  let guide = package </> "docs/user-manual/public-api-guide.md"
      quick = work </> "quickstart"
      wrong = work </> "wrong-quickstart"
      extract input dir = callProcess checker ["quickstart",input,dir </> "QuickstartCheck.hs"]
      compile dir = ghcArgs ++ ["--make","-fno-code","-i","-i" ++ dir] ++ visibility ++ packages ["base","bytestring","text",package] ++ [consumer "ImportQuickstart.hs"]
  mapM_ createDirectory [quick,wrong]
  extract guide quick
  callProcess "cmp" [example "QuickstartCheck.hs",quick </> "QuickstartCheck.hs"]
  stack (compile quick)
  let rename line = case stripPrefix "module QuickstartCheck " line of
        Just suffix -> "-- module QuickstartCheck\nmodule WrongQuickstart " ++ suffix
        Nothing -> line
      wrongGuide = work </> "wrong-quickstart.md"
  readFile guide >>= writeFile wrongGuide . unlines . map rename . lines
  extract wrongGuide wrong
  expectFailure (work </> "wrong-quickstart.log") ["File name does not match module name"] "stack" (stackFlags ++ compile wrong)

  stack (["haddock","ollama-api:lib","--no-haddock-deps"] ++ strict)
  dist <- output "stack" (stackFlags ++ ["path","--dist-dir"])
  let docRoot = package </> dist </> "doc/html/ollama-api"
      doc page = docRoot </> ("Ollama-Native-" ++ page ++ ".html")
  forM_ [("Contracts",["id=\"v:parseKeepAlive\"","id=\"v:questionDefinitions\""]),
         ("Operations",["href=\"Ollama-Native-Contracts.html","href=\"Ollama-Native-Contracts.html#v:finalMessage\"",
                        "href=\"Ollama-Native-Framing.html","href=\"https://github.com/black-belt-badger/ollama-client\""]),
         ("Framing",["href=\"Ollama-Native-Operations.html"])] $ \(page,needles) -> do
    html <- readFile (doc page)
    forM_ needles $ \needle -> require (isInfixOf needle html) ("Missing in Haddock " ++ page ++ ": " ++ needle)
  putStrLn ("Checking Markdown link targets in Haddock output: " ++ docRoot)
  callProcess checker ["doc-links",docRoot]
  callProcess manual [root, "--check-haddock", docRoot]
  registrationChecks checker work
  let reject f msgs args = expectFailure ("probes" </> f <.> "log") msgs "stack" (stackFlags ++ ghcArgs ++ args)
      prompt f msgs = reject f msgs (["-fno-code","-i"] ++ visibility ++ ["-Werror=missing-fields"] ++ packages ["base",package] ++ [consumer (f <.> "hs")])
  prompt "PromptMissing" ["Werror=missing-fields","legacyEmbeddingsPrompt ::"]
  prompt "PromptNull" ["Couldn't match expected type","with actual type"]
  mismatch <- lines <$> readFile "probes/PromptNull.log"
  forM_ [("Couldn't match expected type", "Text"), ("with actual type", "Maybe")] $ \(phrase,typ) ->
    require (any (\line -> isInfixOf phrase line && isInfixOf typ line) mismatch)
      ("Unexpected null-prompt type diagnostic: " ++ unlines mismatch)
  let rejectImport modName member reason = do
        let stem = modName ++ if null member then "" else "." ++ member
            src = "probes" </> stem <.> "hs"
            imports = modName ++ if null member then "" else " (" ++ member ++ ")"
        writeFile src ("module Probe where\nimport " ++ imports ++ "\n")
        reject stem [modName,reason] (["-fno-code","-i","-hide-all-packages"] ++ packages ["base",package] ++ [src])
  forM_ (words "CheckedJSON ExactJSON JSONEndpoint NativeDecision NativeInference NativeModels") $ \m ->
    rejectImport ("Ollama.Internal." ++ m) "" "hidden module"
  forM_ (words "decodeChecked scanNumbers validateDocument valueRemainder") $ \name ->
    rejectImport "Ollama.JSON" name "does not export"
  forM_ opaque $ \(m,t,c) -> rejectImport ("Ollama." ++ m) (t ++ "(" ++ c ++ ")") "does not export"
  putStrLn "Verified the consumer and negative import probes against the checked source distribution"

registrationChecks :: FilePath -> FilePath -> IO ()
registrationChecks checker work = withVar "LC_ALL" "C.UTF-8" $ do
  let stackPath flag = output "stack" (stackFlags ++ ["path",flag])
      registration = work </> "registration.txt"
      dump = ["--no-user-package-db","--expand-pkgroot","dump"]
      check file prefix = ["registration",file,prefix]
  install <- stackPath "--local-install-root"
  redirect "stack" (stackFlags ++ ["exec","ghc-pkg","--"] ++ dump) registration
  callProcess checker (check registration install)
  text <- readFile registration
  let missing = work </> "missing-name.txt"
      duplicate = work </> "duplicate-id.txt"
  writeFile missing (unlines (filter ((/= ["name:","ghc-prim"]) . take 2 . words) (lines text)))
  expectFailure (missing <.> "log") ["Missing registered package name:"] checker (check missing install)
  writeFile duplicate (text ++ "\n---\n" ++ text)
  expectFailure (duplicate <.> "log") ["Missing or duplicate GHC package registration ID"] checker (check duplicate install)

  localDb <- stackPath "--local-pkg-db"
  snapshotDb <- stackPath "--snapshot-pkg-db"
  let fixture = work </> "installed bücher"
      db = fixture </> "pkgdb"
      quoted = work </> "quoted-registration.txt"
      replaceImports [] = []
      replaceImports (line:rest)
        | isPrefixOf "import-dirs:" line = "import-dirs: \"${pkgroot}/import dir\"" : replaceImports (dropWhile (any isSpace . take 1) rest)
        | otherwise = line : replaceImports rest
  createDirectoryIfMissing True (fixture </> "import dir")
  callProcess "ghc-pkg" ["init",db]
  configs <- filter (\f -> isPrefixOf "ollama-api-" f && isSuffixOf ".conf" f) <$> listDirectory localDb
  conf <- case configs of
    [f] -> pure (localDb </> f)
    _ -> die "Expected exactly one installed ollama-api configuration"
  readFile conf >>= writeFile (db </> "ollama-api.conf") . unlines . replaceImports . lines
  callProcess "ghc-pkg" ["--package-db",db,"recache"]
  withVar "GHC_PACKAGE_PATH" (db ++ ":" ++ snapshotDb ++ ":") (redirect "ghc-pkg" dump quoted)
  printed <- readFile quoted
  require (isInfixOf "installed b\\252cher/import dir\"" printed) "Expected quoted Unicode path from ghc-pkg"
  callProcess checker (check quoted fixture)
  expectFailure (quoted <.> "log") ["Library was not installed by the external Stack project"] checker (check quoted install)


opaque :: [(String,String,String)]
opaque =
  [ ("BlobDigest", "BlobDigest", "BlobDigest")
  , ("Delete", "DeleteRequest", "DeleteRequest")
  , ("Embed", "EmbedRequest", "EmbedRequest")
  , ("Endpoint", "JSONEndpoint", "JSONEndpoint")
  , ("Endpoint", "CloudOrigin", "CloudOrigin")
  , ("Image", "ImageRequest", "ImageRequest")
  , ("JSON", "CheckedObject", "CheckedObject")
  , ("Model", "Model", "Model")
  , ("Native", "CreateConfig", "CreateConfig")
  , ("Native.Contracts", "ChatInput", "ChatInput")
  , ("Native.Contracts", "GenerateInput", "GenerateInput")
  , ("Native.Contracts", "EmbedRequest", "EmbedRequest")
  , ("Native.Contracts", "MediaItem", "MediaItem")
  , ("Native.Contracts", "NativeSystemOneRequest", "NativeSystemOneRequest")
  , ("Native.Contracts", "NonEmptyText", "NonEmptyText")
  , ("Native.Framing", "Framer", "Framer")
  , ("Native.Framing", "PositiveByteCount", "PositiveByteCount")
  , ("Native.Operations", "PreparedSingle", "PreparedSingle")
  , ("Native.Operations", "PreparedStream", "PreparedStream")
  , ("Native.Operations", "PreparedUpload", "PreparedUpload")
  , ("Native.Operations", "RequestHead", "RequestHead")
  , ("Reply", "Reply", "Reply")
  , ("SystemOne", "Questions", "Questions")
  , ("SystemOne", "State", "State")
  , ("SystemOne", "SystemOneKeepAlive", "Residency")
  , ("SystemOne", "SystemOneKeepAlive", "KeepAliveSeconds")
  , ("SystemOne", "Media", "Media")
  , ("SystemOne", "SystemOneRequest", "SystemOneRequest")
  , ("Web", "SearchRequest", "SearchRequest")
  , ("Web", "FetchRequest", "FetchRequest")
  ]
