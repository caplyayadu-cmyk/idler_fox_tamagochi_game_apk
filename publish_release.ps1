#requires -Version 7.0
[CmdletBinding(DefaultParameterSetName='Publish')]
param(
    [Parameter(Mandatory)][ValidatePattern('^v[0-9]+\.[0-9]+\.[0-9]+$')][string]$Tag,
    [Parameter(ParameterSetName='Stage')][switch]$UploadDraft,
    [Parameter(ParameterSetName='Check')][switch]$VerifyOnly
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$releaseRepo = 'caplyayadu-cmyk/idler_fox_tamagochi_game_apk'
$releaseUrl = "https://github.com/$releaseRepo/releases"
$manifest = Join-Path $PSScriptRoot 'latest.json'
$apk = Join-Path $PSScriptRoot 'idlerfox.apk'
$stageHint = "Run publish_release.ps1 -Tag $Tag -UploadDraft to sync a reviewed build without rebuilding."
if (!(Test-Path -LiteralPath $apk -PathType Leaf) -or !(Test-Path -LiteralPath $manifest -PathType Leaf)) {
    throw "Run prepare_release.ps1 -Tag $Tag first."
}
if ((Get-Item -LiteralPath $manifest).Length -gt 64KB) { throw 'Manifest exceeds 64 KiB.' }
$data = Get-Content -LiteralPath $manifest -Raw -Encoding utf8 | ConvertFrom-Json
if ($data.package_name -cne 'com.idlerfox.game' -or "v$($data.version_name)" -cne $Tag -or
    $data.version_code -isnot [long] -or $data.version_code -lt 1 -or $data.version_code -gt 2100000000 -or
    $data.apk_url -cne "$releaseUrl/download/$Tag/idlerfox.apk" -or $data.changelog -isnot [string] -or
    !$data.changelog.Trim() -or $data.changelog.Length -gt 8000) {
    throw "Invalid package, version, URL or notes in latest.json for $Tag. Check prepare_release.ps1 output."
}
$localFiles = foreach ($path in @($apk, $manifest)) {
    $file = Get-Item -LiteralPath $path
    $digest = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    [pscustomobject]@{ Name=$file.Name; Path=$file.FullName; Size=$file.Length; Digest="sha256:$digest" }
}
if ($localFiles[0].Size -lt 1 -or $localFiles[0].Size -gt 512MB -or $localFiles[0].Size -ne $data.size -or
    $localFiles[0].Digest -cne "sha256:$($data.sha256)") { throw 'Local APK does not match latest.json or exceeds 512 MiB.' }
Write-Host "Local $Tag ($($data.version_code)), $($data.size) bytes, SHA-256 $($data.sha256)"
$null = Get-Command gh -ErrorAction Stop

function Invoke-ReleaseCli([string[]]$Arguments) {
    $response = & gh release @Arguments --repo $releaseRepo 2>&1
    $status = $LASTEXITCODE
    $message = $response -join [Environment]::NewLine
    if ($status -ne 0) {
        throw "gh release $($Arguments[0]) failed ($status). $message Check network/sandbox access to api.github.com and gh auth status. Git SSH and GitHub API access are separate."
    }
    return $message
}

function Get-FoxRelease {
    $record = Invoke-ReleaseCli @('view', $Tag, '--json', 'tagName,isDraft,isPrerelease,assets,body,url') | ConvertFrom-Json
    if ($record.tagName -cne $Tag -or $record.isDraft -isnot [bool] -or $record.isPrerelease) {
        throw "Unexpected GitHub record for $Tag. Check the repository and release type."
    }
    # Draft browser URLs can be untagged-*. Only the release tagName identifies the draft.
    return $record
}

function Test-FoxAsset($Record, $LocalFile) {
    $matching = @($Record.assets | Where-Object name -CEQ $LocalFile.Name)
    return ($matching.Count -eq 1 -and $matching[0].state -ceq 'uploaded' -and
        $matching[0].size -eq $LocalFile.Size -and $matching[0].digest -ceq $LocalFile.Digest)
}

function Assert-FoxAssets($Record) {
    foreach ($file in $localFiles) {
        if (!(Test-FoxAsset $Record $file)) {
            if (!$Record.isDraft) { throw "Published $Tag differs at $($file.Name). Use a new version. Published assets are immutable." }
            throw "Draft $($file.Name) differs or is missing. Publication blocked. $stageHint"
        }
    }
    if ($Record.assets.Count -ne 2) { throw "Unexpected additional attachments for $Tag. Inspect the release." }
    if ($Record.isDraft -and ($Record.body -replace '\r', '').Trim() -cne ($data.changelog -replace '\r', '').Trim()) {
        throw "Draft notes differ from latest.json. $stageHint"
    }
    Write-Host "Verified GitHub sizes and SHA-256 for idlerfox.apk and latest.json ($Tag)."
}

if ($UploadDraft) {
    $known = Invoke-ReleaseCli @('list', '--limit', '100', '--json', 'tagName,isDraft') | ConvertFrom-Json
    $existing = @($known | Where-Object tagName -CEQ $Tag)
    if ($existing.Count -gt 1) { throw "Ambiguous releases for $Tag." }
    $notesPath = [IO.Path]::GetTempFileName()
    try {
        [IO.File]::WriteAllText($notesPath, $data.changelog, [Text.UTF8Encoding]::new($false))
        if (!$existing.Count) {
            $null = Invoke-ReleaseCli @('create', $Tag, '--draft', '--title', "Idler Fox $($data.version_name)", '--notes-file', $notesPath)
        }
        $release = Get-FoxRelease
        if (!$release.isDraft) { throw "Already published $Tag. Use -VerifyOnly or prepare a new tag." }
        if (($release.body -replace '\r', '').Trim() -cne ($data.changelog -replace '\r', '').Trim()) {
            $null = Invoke-ReleaseCli @('edit', $Tag, '--draft=true', '--notes-file', $notesPath)
        }
        foreach ($file in $localFiles) {
            if (Test-FoxAsset $release $file) { continue }
            Write-Host "Uploading $($file.Name) to draft $Tag..."
            $null = Invoke-ReleaseCli @('upload', $Tag, $file.Path, '--clobber')
            $release = Get-FoxRelease
            if (!$release.isDraft) { throw "Release $Tag is no longer a draft." }
        }
    } finally {
        Remove-Item -LiteralPath $notesPath -ErrorAction SilentlyContinue
    }
}
$release = Get-FoxRelease
Assert-FoxAssets $release
if ($release.isDraft) {
    if ($UploadDraft -or $VerifyOnly) {
        Write-Host "Draft $Tag ready. To publish after review, run publish_release.ps1 -Tag $Tag"
        return
    }
    Write-Host "Publishing verified draft $Tag..."
    $null = Invoke-ReleaseCli @('edit', $Tag, '--draft=false')
    $release = Get-FoxRelease
    if ($release.isDraft) { throw "GitHub still reports a draft for $Tag. Check with -VerifyOnly." }
    Assert-FoxAssets $release
}
Write-Host "Published $Tag at $($release.url). Checking the public updater URL..."
$manifestCopy = [IO.Path]::GetTempFileName()
try {
    for ($attempt = 1; $attempt -le 6; $attempt++) {
        & curl.exe --fail --location --silent --show-error --max-time 20 --max-filesize 65536 --proto '=https' "$releaseUrl/latest/download/latest.json" --output $manifestCopy
        if ($LASTEXITCODE -eq 0 -and (Get-FileHash -LiteralPath $manifestCopy -Algorithm SHA256).Hash -ieq $localFiles[1].Digest.Substring(7)) {
            Write-Host "Verified stable latest.json for $Tag. $($data.apk_url)"
            return
        }
        if ($attempt -lt 6) { Start-Sleep -Seconds 4 }
    }
    throw "GitHub has published $Tag, but the stable manifest is unavailable or different. Retry publish_release.ps1 -Tag $Tag -VerifyOnly. Do not upload again."
} finally {
    Remove-Item -LiteralPath $manifestCopy -ErrorAction SilentlyContinue
}
