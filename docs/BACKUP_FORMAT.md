# `.focusvaultbackup` format (version 1)

A single-file, streaming container. It is a custom format because iOS has no public unzip
API, and this format can be read in ~50 lines of any language.
Implementation: `Packages/FocusVaultCore/Sources/FocusVaultCore/BackupContainer.swift`.

```
offset  size   field
0       8      magic "FVBACKUP" (ASCII)
8       2      format version, UInt16 big-endian (= 1)
then repeated entries:
        1      tag 0x01
        4      path length N, UInt32 BE (1…1024)
        N      path, UTF-8, relative, "/"-separated, no "..", no leading "/"
        8      data length L, UInt64 BE
        L      bytes
then the trailer:
        1      tag 0xFF
        32     SHA-256 of every byte from offset 0 up to (not including) the trailer tag
```

`manifest.json` is always the **last** entry:

```json
{
  "formatVersion": 1,
  "dataSchemaVersion": 1,
  "appVersion": "1.0.0 (1)",
  "createdAt": "2026-12-14T20:00:00Z",
  "isEncrypted": false,
  "counts": { "tasks": 120, "pages": 40, "attachments": 12 },
  "entries": [ { "path": "data.json", "size": 81234, "sha256": "…" }, … ]
}
```

Planned entries: `data.json` (all records as versioned Codable DTOs, linked by UUID),
`settings.json`, `Attachments/…`, `Images/…` (same relative paths as on device).

## Verification on import (all before any existing data is touched)

1. Magic and format version. Unknown versions are rejected.
2. Entries are streamed into a staging directory. Every path is checked with
   `FileSafety.resolve` (no traversal, no absolute paths). Duplicate paths are rejected.
3. The archive-wide SHA-256 trailer must match, which catches truncation and bit rot.
4. The manifest must decode, `dataSchemaVersion` must be ≤ the app's, and every entry's size
   and SHA-256 must match. No extra or missing entries are allowed.
5. Only then does restore (replacement) swap data in, after explicit user confirmation.

The core tests cover a round trip, a corrupted byte, truncation, a newer schema, a non-backup
file and a path-traversal entry.
