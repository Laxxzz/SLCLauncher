<#
.SYNOPSIS
    Posts a published GitHub release's patch notes to the SLCLauncher releases
    channel in Discord, in the same format as SimpleLootCouncil's posts.

.DESCRIPTION
    Run by .github\workflows\discord-release.yml when a release is published.
    Drafts and prereleases are never posted. The notes are the release's
    "What's new" section (the whole body if it has none).

    A posted release gets a hidden <!-- discord-posted --> comment at the end of
    its body, and is not posted again while that comment is there. -Replace
    posts it anyway.

    Needs gh, and GH_TOKEN on a runner. Sending needs SLCLAUNCHER_DISCORD_WEBHOOK,
    the webhook URL of the releases channel; -DryRun needs no webhook.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\.github\scripts\Post-DiscordRelease.ps1 -Tag v2.7.2 -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Tag,
    [string]$Repo = 'Laxxzz/SLCLauncher',
    [switch]$DryRun,
    [switch]$Replace
)

$ErrorActionPreference = 'Stop'
# gh writes UTF-8; Windows PowerShell would read it in the console codepage.
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$name      = 'SLCLauncher'
$channelId = '1588060122897453116'
$color     = 0xE8B04A
$marker    = '<!-- discord-posted -->'

$json = gh api "repos/$Repo/releases/tags/$Tag"
if ($LASTEXITCODE -ne 0) { throw "no published release $Tag on $Repo" }
$release = ($json -join "`n") | ConvertFrom-Json

if ($release.draft -or $release.prerelease) {
    Write-Host "$Tag is a draft or prerelease: not posted"
    return
}
$body = [string]$release.body
if ($body.Contains($marker) -and -not $Replace -and -not $DryRun) {
    Write-Host "$Tag was already posted: nothing sent"
    return
}

$text = $body -replace "`r", ''
$section = [regex]::Match($text, "(?ms)^##[ \t]+What.s new[^\n]*\n(.*?)(?=^##[ \t]|\z)")
if ($section.Success) { $text = $section.Groups[1].Value }
else { Write-Warning "$Tag has no ""What's new"" section: posting the whole body" }
$text = ($text -replace '(?s)<!--.*?-->', '').Trim()
if (-not $text) { throw "$Tag has no release notes to post" }

# Same splitting as SimpleLootCouncil's publisher: embeds of at most 4000
# characters, and another message before Discord's 6000 per message.
$pieces = @(); $cur = ''
foreach ($line in $text -split "`n") {
    while ($line.Length -gt 4000) {
        if ($cur) { $pieces += $cur; $cur = '' }
        $pieces += $line.Substring(0, 4000); $line = $line.Substring(4000)
    }
    if ($cur.Length + $line.Length + 1 -gt 4000) { $pieces += $cur; $cur = $line }
    else { $cur = if ($cur) { "$cur`n$line" } else { $line } }
}
if ($cur) { $pieces += $cur }

$title = "$name $($Tag -replace '^v', '')"
$messages = @(); $embeds = @(); $size = 0
foreach ($p in $pieces) {
    if ($embeds.Count -gt 0 -and ($size + $p.Length -gt 5800 -or $embeds.Count -ge 10)) {
        $messages += , $embeds; $embeds = @(); $size = 0
    }
    $e = [ordered]@{ description = $p; color = $color }
    if ($messages.Count -eq 0 -and $embeds.Count -eq 0) {
        $e = [ordered]@{ title = $title; url = $release.html_url; description = $p; color = $color }
    }
    $embeds += $e; $size += $p.Length
}
$messages += , $embeds
$payloads = @($messages | ForEach-Object {
    [ordered]@{ username = $name; embeds = @($_); allowed_mentions = [ordered]@{ parse = @() } } |
        ConvertTo-Json -Depth 5
})

if ($DryRun) {
    $payloads | ForEach-Object { Write-Host "[dry run] Discord channel $channelId`n$_" }
    return
}

$hook = $env:SLCLAUNCHER_DISCORD_WEBHOOK
if ($hook -notmatch '^https://(canary\.|ptb\.)?discord(app)?\.com/api/webhooks/') {
    throw 'SLCLAUNCHER_DISCORD_WEBHOOK is not set to a Discord webhook URL'
}
# A webhook posts to the channel it was made in, so check it is the right one.
# The error is replaced because the original can carry the webhook URL.
try { $target = (Invoke-RestMethod -UseBasicParsing -Uri $hook).channel_id }
catch { throw 'could not read the webhook: is SLCLAUNCHER_DISCORD_WEBHOOK still valid?' }
if ($target -ne $channelId) { throw "the webhook posts to channel $target, not $channelId" }

foreach ($payload in $payloads) {
    # Bytes, not a string: Windows PowerShell would send the ANSI codepage.
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
    try {
        $null = Invoke-RestMethod -UseBasicParsing -Method Post -Uri "${hook}?wait=true" `
            -ContentType 'application/json; charset=utf-8' -Body $bytes
    }
    catch { throw "Discord refused the post: $($_.ErrorDetails.Message)" }
}
Write-Host "posted $title ($($payloads.Count) message(s))"

if ($body.Contains($marker)) { return }
$patch = [System.IO.Path]::GetTempFileName()
try {
    $update = @{ body = "$($body.TrimEnd())`n`n$marker" } | ConvertTo-Json
    [System.IO.File]::WriteAllText($patch, $update, (New-Object System.Text.UTF8Encoding($false)))
    $null = gh api -X PATCH "repos/$Repo/releases/$($release.id)" --input $patch
    if ($LASTEXITCODE -ne 0) {
        throw "posted, but could not mark $Tag as posted: add $marker to its notes, do not run this again"
    }
}
finally { Remove-Item $patch -Force -ErrorAction SilentlyContinue }
