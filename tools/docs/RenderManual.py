"""Render the package manuals and verify the reader's route through Haddock."""

import argparse
from html import escape
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit, urlunsplit


ROOT = Path(__file__).resolve().parents[2]
MANUAL = Path("docs/user-manual")
PAGES = ("README", "public-api-guide", "cookbook", "prepared-operations", "native-coverage")
GUIDE = "public-api-guide.html"
COOKBOOK = "cookbook.html"
CHAT = "chat-and-generate"


def render(source):
    from markdown import Markdown
    from markdown.extensions import Extension
    from markdown.treeprocessors import Treeprocessor

    class ManualLinks(Treeprocessor):
        def run(self, root):
            for link in root.iter("a"):
                url = urlsplit(link.get("href", ""))
                if not (url.scheme or url.netloc) and url.path in {f"{page}.md" for page in PAGES}:
                    link.set("href", urlunsplit(url._replace(path=url.path[:-3] + ".html")))

    class ManualExtension(Extension):
        def extendMarkdown(self, parser):
            parser.treeprocessors.register(ManualLinks(parser), "manual_links", 5)

    parser = Markdown(extensions=["fenced_code", "tables", "toc", ManualExtension()])
    title = source.splitlines()[0].removeprefix("# ")
    return f"""<!doctype html>
<!-- Generated from the matching Markdown by tools/docs/RenderManual.py. -->
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{escape(title)} · ollama-api</title>
<style>
  body {{ color: #202124; background: #fff; font: 1rem/1.6 system-ui, sans-serif;
          max-width: 76rem; margin: auto; padding: 1.5rem; }}
  a {{ color: #174b93; }}
  code {{ background: #f3f5f7; overflow-wrap: anywhere; }}
  pre {{ background: #f3f5f7; overflow: auto; padding: .8rem; }}
  table {{ display: block; overflow: auto; border-collapse: collapse; }}
  th, td {{ border: 1px solid #c8cdd3; padding: .4rem .65rem; vertical-align: top; }}
  th {{ background: #f3f5f7; text-align: left; }}
</style>
</head>
<body>
<main>
{parser.convert(source)}
</main>
</body>
</html>
"""


class Document(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.links = set()
        self.anchors = {}
        self.feed(path.read_text(encoding="utf-8"))
        self.close()

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if tag == "a" and attributes.get("href"):
            self.links.add(attributes["href"])
        if attributes.get("id"):
            self.anchors[attributes["id"]] = tag


def check_links(root):
    root = root.resolve()
    manual = root / MANUAL
    pages = {manual / f"{stem}.html": Document(manual / f"{stem}.html") for stem in PAGES}
    for path, document in pages.items():
        for href in sorted(document.links):
            url = urlsplit(href)
            if url.scheme or url.netloc:
                continue
            target = (path.parent / unquote(url.path)).resolve() if url.path else path
            if not target.is_relative_to(root) or not target.is_file():
                raise SystemExit(f"Broken rendered manual link in {path.name}: {href}")
            if url.fragment and (target not in pages or unquote(url.fragment) not in pages[target].anchors):
                raise SystemExit(f"Broken rendered manual heading link in {path.name}: {href}")

    if f"{COOKBOOK}#{CHAT}" not in pages[manual / GUIDE].links:
        raise SystemExit("Rendered guide is missing its clickable Chat recipe link")
    if pages[manual / COOKBOOK].anchors.get(CHAT) != "h2":
        raise SystemExit("Rendered cookbook is missing the Chat and Generate heading")
    if "README.html" not in pages[manual / GUIDE].links:
        raise SystemExit("Rendered guide is missing its manual contents link")
    if f"{GUIDE}#run-the-chat-example" not in pages[manual / "README.html"].links:
        raise SystemExit("Rendered manual contents are missing the Chat quickstart link")
    for module, href in (
        ("Operations", f"{MANUAL}/{GUIDE}#run-the-chat-example"),
        ("Operations", f"{MANUAL}/{COOKBOOK}#{CHAT}"),
        ("Framing", f"{MANUAL}/{GUIDE}#display-the-same-answer-a-piece-at-a-time"),
    ):
        page = root / f"Ollama-Native-{module}.html"
        target, fragment = href.split("#")
        if href not in Document(page).links or fragment not in pages[root / target].anchors:
            raise SystemExit(f"Broken Haddock reader link in {page.name}: {href}")
    print(f"Verified the rendered Haddock guide and cookbook links in {root}")


def main():
    parser = argparse.ArgumentParser(prog="tools/generate-manual", description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="compare generated pages with the checkout")
    mode.add_argument("--check-haddock", type=Path, help="check the HTML shipped in a Haddock directory")
    args = parser.parse_args()
    if args.check_haddock is not None:
        check_links(args.check_haddock)
        return
    for stem in PAGES:
        page = ROOT / MANUAL / stem
        html = render(page.with_suffix(".md").read_text(encoding="utf-8"))
        output = page.with_suffix(".html")
        if args.check:
            if not output.is_file() or output.read_text(encoding="utf-8") != html:
                raise SystemExit(f"Regenerate {output.relative_to(ROOT)} with ./tools/generate-manual")
        else:
            output.write_text(html, encoding="utf-8")


if __name__ == "__main__":
    main()
