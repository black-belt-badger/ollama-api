module Main (main) where

import Control.Concurrent (forkFinally, killThread, newEmptyMVar, putMVar, takeMVar, threadDelay)
import Control.Exception (AsyncException (ThreadKilled), bracket, bracket_, fromException)
import Control.Monad (forM_, unless, when)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as B8
import Data.Char (isSpace)
import Data.List (intercalate, isInfixOf, isPrefixOf, isSuffixOf, stripPrefix)
import Data.Maybe (fromMaybe)
import GHC.Clock (getMonotonicTimeNSec)
import System.Directory
import System.Environment
import System.Exit
import System.FilePath
import System.IO
import System.IO.Error (catchIOError, isDoesNotExistError)
import System.Posix.Signals (nullSignal, signalProcess)
import System.Posix.Files (createLink, createSymbolicLink)
import System.Posix.Temp (mkdtemp)
import System.Process
import System.Timeout (timeout)
import Text.Printf (printf)

package :: String
package = "ollama-api-0.1.3.0"

stackFlags, strict, tests :: [String]
stackFlags = ["--system-ghc","--no-install-ghc","--lock-file","error-on-write"]
strict = ["--ghc-options=-Wall -Wcompat -Werror"]
tests = ["test","--run-tests","--rerun-tests","--ta","--ignore-dot-hspec --seed=9124"] ++ strict

stack :: [String] -> IO ()
stack = callProcess "stack" . (stackFlags ++)

-- Hspec reads environment options and per-directory configuration even when
-- Stack explicitly runs a test suite. Apply the same isolation to both builds.
stackTest :: [String] -> [String] -> IO ()
stackTest settings targets = do
  hspec <- filter (isPrefixOf "HSPEC_" . fst) <$> getEnvironment
  bracket_ (mapM_ (unsetEnv . fst) hspec) (mapM_ (uncurry setEnv) hspec) $
    stack (settings ++ tests ++ targets)

output :: FilePath -> [String] -> IO String
output cmd args = reverse . dropWhile (== '\n') . reverse <$> readProcess cmd args ""

require :: Bool -> String -> IO ()
require ok msg = unless ok (die msg)

timed :: String -> IO a -> IO a
timed label action = do
  start <- getMonotonicTimeNSec
  printf "Verification phase started: %s\n" label
  result <- action
  end <- getMonotonicTimeNSec
  let seconds = fromIntegral (end - start) / 1e9 :: Double
  printf "Verification phase finished: %s (%.3fs)\n" label seconds
  pure result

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
redirect cmd args dest = withBinaryFile dest WriteMode $ \h ->
  withCreateProcess (proc cmd args){std_out=UseHandle h} $ \_ _ _ child -> do
    code <- waitForProcess child
    require (code == ExitSuccess) (cmd ++ " failed")

-- The child publishes its PID before sleeping. Cancel only the parent
-- action and require the OS to report the child gone, including reaping.
checkRedirectCancellation :: FilePath -> IO ()
checkRedirectCancellation work = do
  let ready = work </> "redirect.pid"
      command = "echo $$ > \"$1\" && exec sleep 15"
      action = redirect "sh" ["-c",command,"redirect",ready] (work </> "redirect.out")
      awaitPid = do
        exists <- doesFileExist ready
        contents <- if exists then B8.readFile ready else pure B8.empty
        case B8.readInt contents of
          Just (pid, rest) | rest == B8.pack "\n" -> pure (fromIntegral pid)
          _ -> threadDelay 10000 >> awaitPid
      awaitExit pid = do
        alive <- catchIOError (signalProcess nullSignal pid >> pure True) $ \err ->
          if isDoesNotExistError err then pure False else ioError err
        when alive (threadDelay 10000 >> awaitExit pid)
  finished <- newEmptyMVar
  completed <- timeout 5000000 $
    bracket (forkFinally action (putMVar finished)) killThread $ \worker -> do
      pid <- awaitPid
      killThread worker
      outcome <- takeMVar finished
      case outcome of
        Left err | fromException err == Just ThreadKilled -> awaitExit pid
        _ -> fail "Redirect did not propagate cancellation"
  require (completed == Just ()) "Redirect cancellation or child reaping timed out"

setting :: String -> IO (Maybe String)
setting key = do
  value <- lookupEnv key
  pure $ if value == Just "" then Nothing else value

main :: IO ()
main = do
  root <- getCurrentDirectory
  bin <- takeDirectory <$> getExecutablePath
  let checker = bin </> "check-package"
  args <- getArgs
  case args of
    [] -> verifyRelease root checker "9.10.3"
    [v] | validVersion v -> verifyRelease root checker v
    ["--archive-fixtures"] -> archiveFixtures checker
    ["--hackage-docs", raw, destination] -> prepareHackageDocs checker raw destination
    ["--check-hackage-docs", directory] -> callProcess checker ["check-hackage-docs",directory]
    ["--help"] -> putStrLn usage
    _ -> hPutStrLn stderr usage >> exitWith (ExitFailure 2)
  where
    usage = "Usage: tools/verify-release [GHC_VERSION | --archive-fixtures | " ++
      "--hackage-docs CABAL_DOCS_TARBALL OUTPUT_DIR | --check-hackage-docs EXTRACTED_DOC_ROOT]"
    validVersion v = length parts == 3 && intercalate "." parts == v && all (all digit) parts
      where parts = words [if c == '.' then ' ' else c | c <- v]
            digit c = c >= '0' && c <= '9'

prepareHackageDocs :: FilePath -> FilePath -> FilePath -> IO ()
prepareHackageDocs checker raw destination = do
  let docRoot = package ++ "-docs"
      filename = docRoot <.> "tar.gz"
  require (takeFileName raw == filename) ("Expected a Cabal documentation archive named " ++ filename)
  input <- canonicalizePath raw
  outDir <- canonicalizePath destination
  let final = outDir </> filename
  exists <- doesPathExist final
  require (not exists) ("Documentation output already exists: " ++ final)
  bracket (mkdtemp (outDir </> "hackage-docs.")) removePathForcibly $ \work -> do
    let repacked = work </> filename
        verification = work </> "verify"
    callProcess checker ["repair-hackage-docs",input,work]
    callProcess "tar"
      [ "--format=ustar", "--sort=name", "--mtime=@0"
      , "--owner=0", "--group=0", "--numeric-owner", "--mode=u=rwX,go=rX"
      , "-czf", repacked, "-C", work, docRoot
      ]
    createDirectory verification
    callProcess checker ["check-hackage-docs-archive",repacked,verification]
    createLink repacked final
    callProcess "sha256sum" ["--",final]

archiveFixtures :: FilePath -> IO ()
archiveFixtures checker = do
  callProcess "timeout" ["--kill-after=5s", "90s", checker, "archive-fixtures"]
  driver <- getExecutablePath
  temporary <- getTemporaryDirectory
  bracket (mkdtemp (temporary </> "haddock-fixtures.")) removePathForcibly $ \work -> do
    checkRedirectCancellation work
    let top = package ++ "-docs"
        fixture = work </> "input" </> "candidate"
        tree = fixture </> top
        external = work </> "external"
        destination = work </> "output"
        archive = fixture </> top <.> "tar.gz"
        page = "Ollama-Account.html"
        source = "src/Ollama.Internal.NativeModels.html"
        html = B8.pack "Defined in <a href=\"Ollama-Internal-NativeModels.html\">Ollama.Internal.NativeModels</a>"
        sourceHtml = B8.pack "External source"
        reject label diagnostic entries = do
          callProcess "tar" (["--format=ustar","-czf",archive,"-C",fixture] ++ entries)
          expectFailure (work </> label <.> "log") [diagnostic] driver ["--hackage-docs",archive,destination]
          listDirectory destination >>= \paths -> require (null paths) (label ++ ": left documentation output")
          forM_ [(page,html),(source,sourceHtml)] $ \(path, before) -> do
            actual <- BS.readFile (external </> path)
            require (actual == before) (label ++ ": modified external file " ++ path)
    mapM_ (createDirectoryIfMissing True) [fixture,takeDirectory (external </> source),destination]
    BS.writeFile (external </> page) html
    BS.writeFile (external </> source) sourceHtml
    -- Both the fixture and the driver's staging directory sit two levels
    -- below work, so the archived link would reach the external tree.
    let externalTarget = ".." </> ".." </> "external"
    createSymbolicLink externalTarget tree
    reject "linked-root" "Unexpected TAR member typeflag: 50" [top]
    expectFailure (work </> "linked-audit.log") ["Symlink in package sources"] driver
      ["--check-hackage-docs",addTrailingPathSeparator tree]
    removeFile tree
    createDirectory tree
    createSymbolicLink (".." </> externalTarget </> page) (tree </> page)
    reject "linked-page" "Unexpected TAR member typeflag: 50" [top]
    removeFile (tree </> page)
    BS.writeFile (tree </> page) html
    createLink (tree </> page) (tree </> "other.html")
    reject "hard-linked-page" "Unexpected TAR member typeflag: 49" [top]
    removeFile (tree </> "other.html")
    writeFile (fixture </> "extra") "Unexpected sibling"
    reject "extra-entry" "Unexpected documentation archive paths" [top,"extra"]
    reject "missing-root" "Expected documentation root directory" [top </> page]
    putStrLn "Haddock archive path fixtures passed"

verifyRelease :: FilePath -> FilePath -> String -> IO ()
verifyRelease root checker compiler = do
  hSetBuffering stdout LineBuffering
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
          archives = work </> "candidate"
          external = archives </> "external"
          archive = archives </> package <.> "tar.gz"
          extracted = external </> package
          snapshot input = check ["snapshot-archive",input,archive]
      createDirectory archives
      forM_ supplied snapshot
      timed "Source policy and reader links" $ withVar "PATH" policyPath $ do
        output "ghc" ["--numeric-version"] >>= \v -> require (v == "9.10.3") "Wrong policy compiler"
        check ["source",root]
        check ["doc-links",root]
        when primary (importFixtures checker work)
      let stage = work </> "staging"
          cabalDist = work </> "cabal-sdist"
          inventory = cabalDist </> package <.> "list"
          configure dir pkgs = do
            writeFile (dir </> "stack.yaml") (unlines (settings ++ ["packages:"] ++ map ("  - " ++) pkgs))
            copyFile (project ++ ".lock") (dir </> "stack.yaml.lock")
      timed "Source archive preparation and archive fixtures" $ do
        createDirectory stage
        callProcess "cabal" ["sdist", "--list-only", "--output-directory=" ++ cabalDist]
        check ["stage-source",root,inventory,stage]
        when primary (sourceInventoryFixtures checker root work inventory)
        configure stage ["."]
        withCurrentDirectory stage $
          stack ["--hpack-force","config","build-files"]
        callProcess "cmp" ["ollama-api.cabal",stage </> "ollama-api.cabal"]
        -- The regression concerns the pinned source checker. Run it in the
        -- primary job for each checked revision.
        when primary $ do
          let backslash = work </> "source\\with-backslash"
              manifest = "tools/verification/legacy-0.1.2.0.sha256"
          copyTree stage backslash
          createDirectoryIfMissing True (takeDirectory (backslash </> manifest))
          copyFile manifest (backslash </> manifest)
          withVar "PATH" policyPath (check ["source",backslash])
        archiveFixtures checker
        case supplied of
          Just _ -> pure ()
          Nothing -> do
            withCurrentDirectory stage $
              callProcess "cabal" ["sdist","--output-directory=" ++ cabalDist]
            snapshot (cabalDist </> package <.> "tar.gz")
      createDirectory external
      timed "Checkout build and API tests" $
        stackTest ["--stack-yaml",project] ["ollama-api"]
      timed "Source archive contents and reader links" $ do
        check ["archive",root,archive,external]
        callProcess "sha256sum" ["--",archive]
        packageArchiveFixtures checker root work archive external
        linkFixtures checker archives extracted
      withCurrentDirectory external $ do
        configure "." [package,"consumer","reader"]
        consumerChecks checker root archives
      putStrLn ("Verified the release archive and consumer at Git revision " ++ revision)

sourceInventoryFixtures :: FilePath -> FilePath -> FilePath -> FilePath -> IO ()
sourceInventoryFixtures checker root work inventory = do
  paths <- lines <$> readFile inventory
  let stage = work </> "rejected-staging"
      invalid = work </> "invalid-source.list"
      expected = "./docs/user/cookbook.md"
  createDirectory stage
  require (expected `elem` paths) "Cabal inventory fixture needs the cookbook"
  forM_ [("missing-source", filter (/= expected) paths, "Missing: [\"docs/user/cookbook.md\"]"),
         ("extra-source", "./unreviewed.txt" : paths, "extra: [\"unreviewed.txt\"]")] $ \(name, entries, diagnostic) -> do
    writeFile invalid (unlines entries)
    expectFailure (work </> name <.> "log") [diagnostic] checker ["stage-source",root,invalid,stage]
    listDirectory stage >>= \files -> require (null files) "Rejected source inventory copied files"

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
  let extraDirectory = package </> "docs/user/extra"
      cases = [("sibling","Unexpected extracted archive entry: extra",\t -> writeFile (t </> "extra") ""),
               ("directory","Unexpected extracted archive entry: " ++ extraDirectory,\t -> createDirectory (t </> extraDirectory)),
               ("missing","Missing extracted archive entries:",\t -> removeFile (t </> package </> "docs/user/cookbook.md")),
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
      guide = "docs/user/public-api-guide.md"
      cookbook = "docs/user/cookbook.md"
      mutate file change = readFile (source </> file) >>= writeFile (tree </> file) . unlines . map change . lines
      missingStream = "../../examples/MissingStreamExample.hs"
      checkMissingStream label = expectFailure (work </> label <.> "log")
        ["Broken archive link in " ++ guide ++ ": " ++ missingStream] checker (check tree)
  callProcess checker (check source)
  copyTree source tree
  appendFile readme "\n[Unicode](https://bücher.example/guide) [IPv6](https://[::1]/guide) [File](file:///usr/share/doc/)\n"
  appendFile readme (unlines
    [ "", "[Parsed heading][section]", "", "[section]: #reader-guide-2"
    , "", "## Reader *Guide*", "", "## Reader Guide-1"
    , "", "Reader `Guide`", "--------------"
    , "", "```markdown", "[Literal example](missing.md)"
    , "<a href=\"missing.md\">Literal HTML example</a>", "```"
    ])
  callProcess checker (check tree)
  forM_ [("https://[a:b]/guide","Invalid bracketed host"),("http://","Missing HTTP host"),
         ("https://","Missing HTTP host"),("HTTPS:///guide","Missing HTTP host"),("https://:443/path","Missing HTTP host"),
         ("https://example／other/guide","Unicode normalization introduces a delimiter"),("//example℀other/guide","Unicode normalization introduces a delimiter"),
         ("LICENSE","Relative file link on Hackage"),("missing.md","Broken archive link"),("README.md#missing-heading","Broken archive heading link")] $ \(url,msg) -> do
    copyFile (source </> "README.md") readme
    appendFile readme ("\n[Invalid link](" ++ url ++ ")\n")
    expectFailure (work </> "invalid-link.log") [msg] checker (check tree)
  mutate "README.md" $ \line -> case stripPrefix "- [User manual](" line of
    Just _ -> "- User manual"
    Nothing -> line
  expectFailure (work </> "missing-reader-link.log")
    ["Missing Markdown reader link in README.md:"] checker (check tree)
  copyFile (source </> "README.md") readme
  appendFile readme "\n![Diagram](missing.svg)\n"
  expectFailure (work </> "missing-diagram-image.log")
    ["Broken archive link in README.md: missing.svg"] checker (check tree)
  copyFile (source </> "README.md") readme
  mutate guide $ \line -> case stripPrefix "[`prepareChat`" line of
    Just suffix -> "`prepareChat`" ++ suffix
    Nothing -> line
  expectFailure (work </> "malformed-cookbook-link.log")
    ["Missing Markdown reader link in " ++ guide ++ ": cookbook.md#chat-and-generate"] checker (check tree)
  copyFile (source </> guide) (tree </> guide)
  mutate guide $ \line -> case stripPrefix "The shipped [streaming source](../../examples/StreamExample.hs)" line of
    Just suffix -> "The shipped <a href=\"" ++ missingStream ++ "\">streaming source</a>" ++ suffix
    Nothing -> line
  checkMissingStream "missing-inline-html-source"
  copyFile (source </> guide) (tree </> guide)
  appendFile (tree </> guide) ("\n\n<div>\n<A HREF=\"" ++ missingStream ++ "\">streaming source</A>\n</div>\n")
  checkMissingStream "missing-block-html-source"
  copyFile (source </> guide) (tree </> guide)
  mutate cookbook $ \line ->
    if line == "## Chat and Generate" then "```markdown\n" ++ line ++ "\n```" else line
  expectFailure (work </> "fenced-cookbook-heading.log")
    ["Broken archive heading link", "cookbook.md#chat-and-generate"] checker (check tree)
  copyFile (source </> cookbook) (tree </> cookbook)
  writeFile (tree </> "GEMINI.md") "@missing.md\n"
  expectFailure (work </> "invalid-instruction-import.log")
    ["Expected shared instruction import in GEMINI.md"] checker (check tree)
  copyFile (source </> "GEMINI.md") (tree </> "GEMINI.md")
  writeFile (tree </> ".github/copilot-instructions.md") "[Instructions](../README.md)\n"
  expectFailure (work </> "invalid-instruction-link.log")
    ["Expected shared instruction link in .github/copilot-instructions.md"] checker (check tree)

consumerChecks :: FilePath -> FilePath -> FilePath -> IO ()
consumerChecks checker root work = do
  timed "Cabal package check" $ do
    (code,out,err) <- withCurrentDirectory package (readProcessWithExitCode "cabal" ["check"] "")
    require (code == ExitSuccess && lines (out ++ err) == ["No errors or warnings could be found in the package."]) (out ++ err)
  mapM_ createDirectory ["consumer","reader","probes","example-build"]
  let consumer = root </> "packaging/consumer"
  copyFile (consumer </> "Main.hs") "consumer/Main.hs"
  copyFile (package </> "test/native/DiscoveryChecks.hs") "consumer/DiscoveryChecks.hs"
  copyFile (consumer </> "consumer.cabal.in") "consumer/ollama-api-consumer.cabal"
  forM_ ["Reader.hs","QuickstartCheck.hs","StreamExample.hs","ollama-api-reader.cabal"] $ \name ->
    copyFile (package </> "examples" </> name) ("reader" </> name)
  -- Enabling Haddock in a second invocation makes Stack unregister and rebuild
  -- the library. Generate its docs as part of the clean extracted build.
  timed "Extracted build, API tests and Haddock generation" $
    stackTest ["--haddock","--no-haddock-deps"] ["ollama-api","ollama-api-consumer","ollama-api-reader"]
  timed "Haddock content and reader links" $ haddockChecks checker
  timed "Public API, registration and consumer checks" $ publicApiChecks checker consumer work

publicApiChecks :: FilePath -> FilePath -> FilePath -> IO ()
publicApiChecks checker consumerDir work = do
  stack ["exec","ollama-api-consumer"]
  reader <- lines <$> output "stack" (stackFlags ++ ["exec","ollama-api-reader"])
  require (reader ==
    [ "200 valid body: Hello!"
    , "UnexpectedStatus: 418"
    , "200 invalid body: MalformedResponse"
    , "Stream progress: Hel"
    , "Stream ended: PrematureEOF"
    ]) ("Unexpected installed reader output: " ++ unlines reader)
  putStrLn (unlines reader)
  -- All compiler probes use the same installed archive package. Resolve its
  -- Stack environment once instead of starting Stack for every import.
  ghc <- output "stack" (stackFlags ++ ["path","--compiler-exe"])
  packagePath <- output "stack" (stackFlags ++ ["path","--ghc-package-path"])
  let consumer f = consumerDir </> f
      example f = package </> "examples" </> f
      visibility = ["-hide-all-packages","-Wall","-Wcompat","-Werror"]
      packages = concatMap (\p -> ["-package",p])
      compile = withVar "GHC_PACKAGE_PATH" packagePath . callProcess ghc
      reject logFile messages args =
        withVar "GHC_PACKAGE_PATH" packagePath (expectFailure logFile messages ghc args)
  let binary = "example-build/ollama-offline"
  compile (["--make","-i","-i" ++ example ""] ++ visibility ++ packages ["base","aeson","bytestring","text",package]
         ++ ["-outputdir","example-build","-o",binary,example "Offline.hs"])
  callProcess binary ["all"]
  display <- lines <$> output binary ["stream"]
  require (take 1 (reverse display) == ["Hello!"]) "Unexpected streamed example output"
  let guide = package </> "docs/user/public-api-guide.md"
      quick = work </> "quickstart"
      wrong = work </> "wrong-quickstart"
      extract input dir = callProcess checker ["quickstart",input,dir </> "QuickstartCheck.hs"]
      quickstartArgs dir = ["--make","-fno-code","-i","-i" ++ dir] ++ visibility ++ packages ["base","bytestring","text",package] ++ [consumer "ImportQuickstart.hs"]
  mapM_ createDirectory [quick,wrong]
  extract guide quick
  callProcess "cmp" [example "QuickstartCheck.hs",quick </> "QuickstartCheck.hs"]
  compile (quickstartArgs quick)
  let rename line = case stripPrefix "module QuickstartCheck " line of
        Just suffix -> "-- module QuickstartCheck\nmodule WrongQuickstart " ++ suffix
        Nothing -> line
      wrongGuide = work </> "wrong-quickstart.md"
  readFile guide >>= writeFile wrongGuide . unlines . map rename . lines
  extract wrongGuide wrong
  reject (work </> "wrong-quickstart.log") ["File name does not match module name"] (quickstartArgs wrong)

  registrationChecks checker work
  let rejectProbe f = reject ("probes" </> f <.> "log")
      prompt f msgs = rejectProbe f msgs (["-fno-code","-i"] ++ visibility ++ ["-Werror=missing-fields"] ++ packages ["base",package] ++ [consumer (f <.> "hs")])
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
        rejectProbe stem [modName,reason] (["-fno-code","-i","-hide-all-packages"] ++ packages ["base",package] ++ [src])
  forM_ (words "CheckedJSON ExactJSON JSONEndpoint NativeDecision NativeInference NativeModels Timestamp") $ \m ->
    rejectImport ("Ollama.Internal." ++ m) "" "hidden module"
  forM_ (words "decodeChecked scanNumbers validateDocument valueRemainder") $ \name ->
    rejectImport "Ollama.JSON" name "does not export"
  forM_ opaque $ \(m,t,c) -> rejectImport ("Ollama." ++ m) (t ++ "(" ++ c ++ ")") "does not export"
  putStrLn "Verified the consumer and negative import probes against the checked source distribution"

haddockChecks :: FilePath -> IO ()
haddockChecks checker = do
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
  callProcess checker ["haddock-links",docRoot]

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
