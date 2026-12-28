## Summary

What does this change and why?

## Type of change

- [ ] Bug fix
- [ ] New feature or tool
- [ ] Scoring or tier config update
- [ ] Documentation or assets
- [ ] Refactor with no behavior change

## Testing

Describe how you tested it. For Low-Spec or registry changes, use a disposable VM or mock vault and say so.

- [ ] PowerShell 5.1 parse check passes for every changed `.ps1`.
- [ ] Every changed `.json` parses with `ConvertFrom-Json`.
- [ ] Read-only CLI checks still run: `-Help`, `-Detect`, `-Detect -Json`.
- [ ] Low-Spec preview, warnings, HAGS default No, Tier 1 `AGGRESSIVE` confirmation, and undo still work.
- [ ] No logs, backups, secrets, or personal data are included.

## Screenshots

If this changes the UI or README, attach before and after screenshots.
