# Release archives

Some templates download an archive at deploy time. Example: the SRE agent template downloads a recipe zip and checks its SHA-256. Release archives keep that archive, its URI, and its hash in sync with the repo. Nobody builds, uploads, or edits hashes by hand.

## How it works

1. A template declares archives in `.build.config`.
2. `src/scripts/Build-Archives.ps1` builds each archive from repo files.
3. The script writes the versioned release-asset URI and the SHA-256 into a pin file in the template.
4. After the release is published, `Package-Toolkit -UploadArchives` uploads the same zip to the release.
5. A Pester test (`BuildArchives.Tests.ps1`) fails when a pin file differs from the built archive.

`Build-Toolkit` and `Package-Toolkit` call `Build-Archives` for you. Run it alone with `./Build-Archives`. Add `-Check` to verify without writing.

## Upload

After you publish the release, run `./Package-Toolkit -UploadArchives` (or `./Build-Archives -Upload`). It verifies the build, then runs `gh release upload` for each archive. Requires the `gh` CLI.

## Declare an archive

```json
{
  "archives": [
    {
      "name": "sre-agent-{tag}.zip",
      "files": [
        { "source": "extras-native.json" },
        { "source": "extras-hub.json" },
        { "source": "bicep/apply-extras.sh", "destination": "apply-extras.sh" }
      ],
      "pin": { "file": "recipe-release.json", "uriProperty": "uri", "hashProperty": "sha256" }
    }
  ]
}
```

| Property | Description |
| -------- | ----------- |
| `name` | Asset name. `{tag}` = version tag (for example, `v16`). `{version}` = full version. |
| `files[].source` | Path relative to the template folder. Wildcards allowed. |
| `files[].destination` | Optional. Path in the archive. Default = source path. |
| `pin.file` | JSON file that receives the URI and hash. Other properties are kept. |
| `pin.uriProperty`, `pin.hashProperty` | Optional. Default = `uri`, `sha256`. |

The URI is always `https://github.com/microsoft/finops-toolkit/releases/download/<tag>/<name>`. It never uses `latest` or a mutable preview tag.

## Reproducible output

Same inputs always give the same bytes, on any OS:

- Entries are stored (not compressed) and sorted by path.
- Text files use LF line endings. Files with NUL bytes are copied as is.
- Timestamps are fixed to 1980-01-01. File modes are fixed (`.sh` = 0755, others = 0644).

## Change a pinned file

1. Edit the source files.
2. Run `./Build-Archives` and commit the updated pin file.
3. The Pester test fails with a stale pin if you skip step 2.
