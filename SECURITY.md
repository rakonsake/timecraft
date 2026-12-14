# Security policy

## Report a vulnerability privately

Use [GitHub private vulnerability reporting](https://github.com/rakonsake/timecraft/security/advisories/new) for suspected security or privacy issues. Examples include diary text appearing in a shared folder when sharing is off, unintended disclosure of attachment contents, or an import writing outside its intended folder.

Keep sensitive details out of public issues, discussions, and pull requests. In the private report, include what you can safely share.

- TimeCraft version or commit, Windows or macOS version, and installation method
- Affected feature, relevant settings, and whether sync was enabled
- Steps to reproduce with fictional records and disposable files
- Expected behavior, observed behavior, and possible impact

Never send passwords, Keychain items, encryption keys, real client records, or full data directories. Redact personal paths, device names, and identifiers from screenshots and logs. Keep follow-up discussion in the private advisory until disclosure is coordinated.

## Versions and fixes

Please identify the exact affected version, even if you use an older build. The current development branch is `main`. Check the [changelog](CHANGELOG.md) for published fixes. There is no guaranteed response time or backport schedule.

## Protect your data

The macOS app encrypts attachment contents and filenames before attachment sync. Record sync logs, local data, backup snapshots, and plain folder exports can contain readable information. Restrict access to those locations. Review diary sharing on each device before connecting and keep a separate backup. See the [user guide](USER-GUIDE.md) for details.

For ordinary bugs involving fictional data only, use the [public issue forms](https://github.com/rakonsake/timecraft/issues/new/choose).
