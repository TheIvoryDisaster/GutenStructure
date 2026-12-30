# Strip attribution

`scripts/strip_attribution.py` removes Claude attribution from the descriptions of one author's pull requests: `Co-Authored-By` lines
naming Claude or Anthropic, `Claude-Session` lines, `Generated with/by Claude Code` lines (with the rule above a footer), claude.ai session
links, `Requested by` lines and claude.ai project thread links. The hidden `claude-projects-attribution` comment stays. Tests
`tests/test_strip_attribution.py`.

- `.github/workflows/strip-attribution.yml` runs it every 15 minutes on TheIvoryDisaster's pull requests updated in the last 72 hours
  (GitHub drops many scheduled runs, so each run looks well past the last one), in Meitou-Modding-Ecosystem (org bot App) and TheIvoryDisaster's own repositories (`GUTENSTRUCTURE_ADMIN_TOKEN`). A manual run reads every
  pull request and only lists them unless `apply` is ticked.
- By hand, for repositories the workflow can't reach (another owner's):

  ```powershell
  $env:GH_TOKEN = gh auth token
  python scripts/strip_attribution.py run --repo OWNER/NAME --author TheIvoryDisaster --apply
  ```
