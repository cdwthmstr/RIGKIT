# Security Policy

## Supported versions

Security fixes are handled on the latest release line. RIGKIT v4.0.0 is the current supported version.

## Reporting a vulnerability

Please report security issues privately through the repository's **Security** tab using GitHub private vulnerability reporting, or open a minimal issue asking for a private contact channel without sharing exploit details.

Useful reports include the affected RIGKIT version, Windows version, PowerShell version, the exact command or menu path involved, and the impact you observed. Do not include personal logs, registry backups, usernames, computer names, or unredacted reports in a public issue.

## Scope

RIGKIT runs locally with Administrator rights in menu mode and can change Windows registry values, power plans, and caches after confirmation. Reports that are in scope include:

- Unintended writes outside the documented Low-Spec or AMD UMD targets.
- Bypassing preview, HAGS confirmation, Tier 1 `AGGRESSIVE` confirmation, or undo snapshots.
- Redaction failures in `-Export` reports.
- Command or path injection through tool inputs.
- Unsafe defaults that could damage a machine without a clear warning.

Expected behavior that is not a vulnerability:

- Registry, power plan, HAGS, or cleanup changes that run after the user confirms the documented prompt.
- Issues on unsupported Windows versions or PowerShell versions older than 5.1.
- Problems caused by third-party tools, drivers, or modified copies of RIGKIT.
- Cache cleanup removing files, which is documented as non-reversible before you confirm.

## Handling data

RIGKIT is local-only and has no telemetry. `Backups/` and `Logs/` can still contain machine-specific data, so keep them private and never attach them to public issues. Use `-Export` when you need a report that masks MAC addresses, IP addresses, user paths, computer name, and username.
