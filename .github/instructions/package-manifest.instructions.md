---
applyTo: "**/package.yaml,**/*.cabal"
---

# Haskell package manifests

For Hpack packages, edit the owning `package.yaml` and regenerate its Cabal file with Hpack. In this repository, Stack runs Hpack for the root package. For the separate browser package run `cd packaging/browser && hpack`.

Check which component and build flag need each dependency. For the native package, check version bounds against the [Stack snapshot](../../stack.yaml) identified in the [lockfile](../../stack.yaml.lock). For the browser package, use the [Cabal freeze file](../../packaging/browser/cabal.project.freeze). The [dependency inventory](../../docs/dependencies.md) describes the two build plans and which dependencies the default build exercises.
