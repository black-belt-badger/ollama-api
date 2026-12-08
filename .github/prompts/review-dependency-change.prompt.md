Review the supplied Haskell dependency diff. If no diff is attached or described, ask which change to review.

Use the [package guidance](../instructions/package-manifest.instructions.md), the [native manifest](../../package.yaml), the [Stack snapshot](../../stack.yaml), the [browser manifest](../../packaging/browser/package.yaml), and [CI](../workflows/ci.yml) to check:

- The dependency belongs to the right package, component, and flag.
- The version bounds fit the relevant pinned plan and the generated Cabal file reflects the source manifest.
- CI exercises the affected plan or the review identifies the missing check.

Return findings with file locations, explain the impact, and list verification still needed. Review the change without editing files.
