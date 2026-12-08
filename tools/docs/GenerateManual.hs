module Main (main) where

import Control.Monad (forM, forM_, unless, when)
import qualified Data.ByteString as BS
import Data.List (stripPrefix)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import qualified Data.Text as Text
import qualified Data.Text.Encoding as Encoding
import DocLinks (decodePercent, isExternalLink, readUtf8, safeRelative)
import GHC.IO.Encoding (setFileSystemEncoding, setLocaleEncoding, utf8)
import System.Directory (canonicalizePath, doesFileExist, findExecutable)
import System.Environment (getArgs)
import System.Exit (die)
import System.FilePath ((</>), (<.>), replaceExtension, takeDirectory, takeFileName)
import System.Process (readProcess)
import Text.HTML.TagSoup (Tag (..), parseTags, renderTags)

manualDir, guide, cookbook, chat :: String
manualDir = "docs/user-manual"
guide = "public-api-guide.html"
cookbook = "cookbook.html"
chat = "chat-and-generate"

manualPages :: [String]
manualPages = ["README", "public-api-guide", "cookbook", "prepared-operations", "native-coverage"]

usage :: String
usage = "Usage: tools/generate-manual [--check [SOURCE_DIR] | --check-haddock DIR]"

main :: IO ()
main = do
  setFileSystemEncoding utf8
  setLocaleEncoding utf8
  args <- getArgs
  case args of
    [root] -> generate root root False
    [root, "--check"] -> generate root root True
    [root, "--check", source] -> generate root source True
    [_, "--check-haddock", dir] -> checkHaddock dir
    [_, "--help"] -> putStrLn usage
    _ -> die usage

generate :: FilePath -> FilePath -> Bool -> IO ()
generate root source check = do
  pandoc <- findExecutable "pandoc" >>= maybe (die ("Install Pandoc " ++ pandocVersion ++ " and put it on PATH")) pure
  version <- readProcess pandoc ["--version"] ""
  unless (take 1 (lines version) == ["pandoc " ++ pandocVersion])
    (die ("Expected pandoc " ++ pandocVersion ++ ", found " ++ takeWhile (/= '\n') version))
  let template = root </> "tools/docs/manual.html"
  forM_ manualPages $ \stem -> do
    let page = source </> manualDir </> stem
        output = page <.> "html"
    html <- render pandoc template (page <.> "md")
    if check
      then do
        exists <- doesFileExist output
        matches <- if exists then (== html) <$> BS.readFile output else pure False
        unless matches (die ("Regenerate " ++ output ++ " with ./tools/generate-manual"))
      else BS.writeFile output html
  when check $ do
    _ <- checkLinks source
    putStrLn ("Verified generated manuals and relative links in " ++ source)
  where
    pandocVersion = "3.8.3"

render :: FilePath -> FilePath -> FilePath -> IO BS.ByteString
render pandoc template source = do
  markdown <- readUtf8 source
  title <- case lines markdown of
    heading : _ | Just title <- stripPrefix "# " heading -> pure title
    _ -> die ("Expected a level-one heading at the start of " ++ source)
  html <- readProcess pandoc
    [ "--from=commonmark+pipe_tables+gfm_auto_identifiers"
    , "--to=html5", "--wrap=preserve", "--syntax-highlighting=none"
    , "--template=" ++ template, "--metadata=pagetitle:" ++ title
    ] markdown
  pure (Encoding.encodeUtf8 (Text.pack (renderTags (prepareHtml (parseTags html)))))

-- Keep the shipped HTML destinations and the final LF in copied code blocks.
prepareHtml :: [Tag String] -> [Tag String]
prepareHtml (TagOpen "a" attrs : rest) =
  TagOpen "a" [ (key, if key == "href" then manualHref value else value)
              | (key, value) <- attrs ] : prepareHtml rest
prepareHtml (TagOpen "pre" attrs : TagOpen "code" [] : rest)
  | (body, TagClose "code" : TagClose "pre" : following) <- span isText rest =
      TagOpen "pre" (filter ((/= "class") . fst) attrs) :
      TagOpen "code" language :
      body ++ [TagText "\n", TagClose "code", TagClose "pre"] ++ prepareHtml following
  where
    language = [("class", "language-" ++ lang) | Just lang <- [lookup "class" attrs]]
    isText (TagText _) = True
    isText _ = False
prepareHtml (tag : rest) = tag : prepareHtml rest
prepareHtml [] = []

manualHref :: String -> String
manualHref href =
  if takeDirectory path == "." && takeFileName path `elem` map (<.> "md") manualPages
    then replaceExtension path "html" ++ suffix
    else href
  where
    (path, suffix) = break (`elem` ("?#" :: String)) href

data Document = Document
  { links :: Set.Set String
  , anchors :: Map.Map String String
  }

readDocument :: FilePath -> IO Document
readDocument file = do
  tags <- parseTags <$> readUtf8 file
  pure Document
    { links = Set.fromList
        [href | TagOpen "a" attrs <- tags, Just href <- [lookup "href" attrs], not (null href)]
    , anchors = Map.fromList
        [(anchor, tag) | TagOpen tag attrs <- tags, Just anchor <- [lookup "id" attrs], not (null anchor)]
    }

checkLinks :: FilePath -> IO (Map.Map FilePath Document)
checkLinks root = do
  pages <- fmap Map.fromList $ forM manualPages $ \stem -> do
    page <- canonicalizePath (root </> manualDir </> stem <.> "html")
    document <- readDocument page
    pure (page, document)
  forM_ (Map.toList pages) $ \(page, document) ->
    forM_ (links document) $ \href -> do
      let (beforeFragment, fragmentRaw) = break (== '#') href
          rawPath = takeWhile (/= '?') beforeFragment
      external <- isExternalLink rawPath
      unless external $ do
        path <- decodePercent rawPath
        fragment <- decodePercent (drop 1 fragmentRaw)
        target <- canonicalizePath (if null path then page else takeDirectory page </> path)
        exists <- doesFileExist target
        safe <- safeRelative root target
        unless (exists && safe)
          (die ("Broken rendered manual link in " ++ takeFileName page ++ ": " ++ href))
        unless (null fragment || (maybe False (Map.member fragment . anchors) (Map.lookup target pages)))
          (die ("Broken rendered manual heading link in " ++ takeFileName page ++ ": " ++ href))
  pure pages

checkHaddock :: FilePath -> IO ()
checkHaddock dir = do
  root <- canonicalizePath dir
  pages <- checkLinks root
  let pagePath name = root </> manualDir </> name
      readPage name = maybe (die ("Missing rendered manual " ++ name)) pure (Map.lookup (pagePath name) pages)
  contents <- readPage "README.html"
  guidePage <- readPage guide
  cookbookPage <- readPage cookbook
  requireLink guide guidePage "README.html"
  requireLink guide guidePage (cookbook ++ "#" ++ chat)
  requireLink "README.html" contents (guide ++ "#run-the-chat-example")
  unless (Map.lookup chat (anchors cookbookPage) == Just "h2")
    (die "Rendered cookbook is missing the Chat and Generate heading")
  forM_ [ ("Operations", guide, "run-the-chat-example")
        , ("Operations", cookbook, chat)
        , ("Framing", guide, "display-the-same-answer-a-piece-at-a-time")
        ] $ \(modName, page, fragment) -> do
    let file = "Ollama-Native-" ++ modName ++ ".html"
        href = manualDir </> page ++ "#" ++ fragment
    document <- readDocument (root </> file)
    target <- readPage page
    unless (Set.member href (links document) && Map.member fragment (anchors target))
      (die ("Broken Haddock reader link in " ++ file ++ ": " ++ href))
  putStrLn ("Verified the rendered Haddock guide and cookbook links in " ++ root)
  where
    requireLink file document href = unless (Set.member href (links document))
      (die ("Missing rendered manual link in " ++ file ++ ": " ++ href))
