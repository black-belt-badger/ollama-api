---
applyTo: "**/package.yaml,**/*.cabal"
---

# Haskell package manifests

Edit the root [package.yaml](../../package.yaml) and regenerate [ollama-api.cabal](../../ollama-api.cabal) with Stack's bundled Hpack. Use the command in [local verification](../../CONTRIBUTING.md#local-verification).

Check which component needs each dependency. Compare the version bounds with the [default Stack plan](../../stack.yaml) and its [lockfile](../../stack.yaml.lock). Check the [CI workflow](../workflows/ci.yml) and the [pinned compiler plans](../../CONTRIBUTING.md#reproduce-a-ci-job) for coverage of the affected library or test suite.
