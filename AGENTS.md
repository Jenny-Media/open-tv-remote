# AGENTS

## Workflow

- Keep the fork's `main` branch synchronized with upstream `main` by fast-forwarding it. Use `release` as the base for product pull requests.
- Use a topic branch based on `release` for product changes. Push the branch and open a pull request against `release` when authorized. Wait for CI to pass on the current PR head before an authorized merge.
- Bring upstream updates from the fork's `main` into `release` through a pull request with a merge commit so Git retains upstream ancestry.
- Commits: `type(target): description`. Targets are folder names: `app`, `ui`, `core`, `net`, `drivers`, `discovery`, `tools`, `resources`, `repo`.
- Pull request titles use the same format: the title becomes the squash commit and the release notes, so `gh pr create --fill` on a branch name isn't enough.
- `xcodegen generate` after adding, moving or deleting a source file; the Xcode project is generated and not checked in.
- Before pushing, build both platforms the way CI does (`.github/workflows/ci.yml`).

## Releases

- Versions are semver, set by `MARKETING_VERSION` in `project.yml`. Build numbers are assigned on upload.
  - Major: drops support for something people use (a TV brand, an OS version) or changes saved settings in a way that loses them.
  - Minor: anything new people can see or use.
  - Patch: fixes only.
- To release: open a pull request that bumps the version (`chore(repo): release X.Y.Z`), merge it, then `gh release create vX.Y.Z --target release --generate-notes`. Publishing the release runs `.github/workflows/release.yml`, which uploads both platforms to TestFlight and fails if the tag and version disagree.
- Never reuse a version that has been uploaded; fix forward with a patch release.

## Rules

- Nothing may appear on a TV unless the user asked for it: `connect()` never pairs, and discovery never sends anything a TV would show.
- Never send keys, pair, or launch apps on a real TV without asking the person you're working with first. Someone may be watching it.
- No analytics, ads, accounts, third-party SDKs or servers. The app talks only to devices on the local network.

## Docs

- Keep `README.md` short: what this is, how to build it, and links to the other top-level files.
- Contributor, help and policy docs are the standard top-level files (`CONTRIBUTING.md`, `SECURITY.md`, `SUPPORT.md`, `PRIVACY.md`). There is no wiki or website.
- Never restate the code: no copies of ports, protocol details, key maps, file layouts or settings. Link to the source instead; copies drift.
- Keep non-obvious constraints close to the affected code in a focused test or comment. Consult existing project notes when relevant.
- No plans, design notes or "what we did" write-ups. Plans live in the issue or pull request; git keeps the history.
- Do not edit docs as a side effect of an unrelated task. Update a doc only when what it says has stopped being true.
