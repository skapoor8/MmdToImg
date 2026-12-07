# Original Culprit PLAN.md Diagrams

```mermaid
flowchart TD
  Pub["Stable release publication\n(PublishRelease / PublishGitHubRelease / PublishStableRelease)"]
  Pub --> Tag["Create or reuse immutable vMAJOR.MINOR.PATCH tag"]
  Tag --> GH["Run GoReleaser to publish GitHub release"]
  GH -->|"fails"| ErrGH["Return error; floating tag untouched"]
  GH -->|"succeeds"| Opt{"workspace.release.floating_major_tags?"}
  Opt -->|"false or omitted"| Done["Done"]
  Opt -->|"true"| Stable{"Strict vMAJOR.MINOR.PATCH?"}
  Stable -->|"no (RC)"| Done
  Stable -->|"yes"| Latest{"Highest stable tag in major?"}
  Latest -->|"no"| Skip["Skip move; log message"]
  Latest -->|"yes"| Push["Set local refs/tags/vMAJOR and force-push to origin"]
  Push -->|"fails"| Rollback["Restore local vMAJOR ref; return error"]
  Push -->|"succeeds or already up to date"| Done
```

```mermaid
flowchart TD
  Manifest["premise.yaml with workspace.release"] --> Unknown{"Unknown key?"}
  Unknown -->|"yes"| RejectManifest["Reject manifest load"]
  Unknown -->|"no"| ValidManifest["State: Valid manifest"]
  ValidManifest --> Mode{"floating_major_tags?"}
  Mode -->|"false or omitted"| NoFloat["Publish stable v0.1.0; no v0 tag"]
  Mode -->|"true"| Channel{"Release channel"}
  Channel -->|"rc (v0.1.0-rc.1)"| NoFloatRC["Publish RC; no v0 tag"]
  Channel -->|"stable"| GoRel{"GoReleaser succeeds?"}
  GoRel -->|"no"| NoFloatErr["Fail release; v0 untouched"]
  GoRel -->|"yes"| StatePublished["State: Stable GitHub release published"]
  StatePublished --> First["No v0 exists -> create v0 at HEAD"]
  StatePublished --> Advance["v0 at older commit -> move v0 to HEAD"]
  StatePublished --> Retry["v0 already at HEAD -> succeed idempotently"]
  StatePublished --> Older["Higher v1.3.0 exists when publishing v1.2.0 -> keep v1 unchanged"]
  StatePublished --> PushFail["Remote push fails -> restore local v0 and return error"]
```
