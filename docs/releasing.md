# Releasing

Publishing a release on GitHub posts its patch notes to the SLCLauncher releases
channel in Discord (`.github/workflows/discord-release.yml`), in the same format
as SimpleLootCouncil's posts.

- **Notes:** the post carries the release's `## What's new in <version>` section,
  so keep that heading. Without it the whole body is posted.
- **Drafts and prereleases** are not posted. Promoting a prerelease posts it.
- **Once only:** a posted release gets a hidden `<!-- discord-posted -->` comment
  at the end of its notes. Editing the notes with `--notes-file` drops it, which
  matters only if the release is then re-published or the workflow re-run.
  Changing notes does not update or repeat the post.
- **Preview** (sends nothing):
  `.\.github\scripts\Post-DiscordRelease.ps1 -Tag v2.7.2 -DryRun`
- **Retry or post an earlier release:** Actions, *Discord release post*, *Run
  workflow*, enter the tag and untick *Only print the post*.

## Setup (once)

1. In Discord, open the releases channel under SLCLauncher, then *Edit Channel >
   Integrations > Webhooks > New Webhook*, and copy its URL.
2. On GitHub: *Settings > Secrets and variables > Actions > New repository
   secret*, named `SLCLAUNCHER_DISCORD_WEBHOOK`, with that URL as the value.

The script refuses a webhook that belongs to any other channel.
