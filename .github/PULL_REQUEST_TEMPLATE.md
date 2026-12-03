## Summary

<!-- Describe what changed and why. Link the issue: Fixes #123 -->

## Area

- [ ] Electron desktop shell (`app/`)
- [ ] `GmacKit`, `GmacBridge`, or `GmacCmd`
- [ ] Runtime assembly or scripts
- [ ] Documentation

## Testing

<!-- Exact commands run and their result. State what could not be run. -->

- [ ] `swift test --package-path GmacKit` (when `GmacKit` logic changed)
- [ ] `cd app && npm run typecheck && npm test && npm run build` (when `app/` changed)
- [ ] `swiftformat --lint . && swiftlint --strict`
- [ ] `python3 scripts/build-docs-site.py` (when mirrored documentation changed)
- [ ] `./scripts/scan-secrets.sh`
- [ ] Screenshots or recordings attached (when UI changed)

## Checklist

- [ ] One focused change; no unrelated reformatting or refactoring
- [ ] Swift files retain the GPL header
- [ ] Changelog updated under `[Unreleased]` for user-facing changes
- [ ] Documentation updated where behaviour or paths changed
- [ ] No secrets, keys, certificates, or personal diagnostics in the diff
- [ ] Commits are scoped and signed off (`git commit -s`)
- [ ] Working branch to be deleted after merge

## Notes for reviewers

<!-- Trade-offs, follow-ups, known limitations. -->
