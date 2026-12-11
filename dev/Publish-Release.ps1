# One command to ship a version: build + sign the zip, push main and the tag, publish the GitHub release (as Latest),
# then download it again and compare it with the local build.
#   1. Bump $AppVersion in messenger\OfficeMessenger.ps1, update CHANGELOG.md, commit.
#   2. powershell -ExecutionPolicy Bypass -File dev\Publish-Release.ps1          (add -DryRun to only check and build)
#
# The private signing key stays on this PC (see Build-Release.ps1); nothing secret is sent to GitHub.
# GitHub login: uses its own gh config folder (default %USERPROFILE%\.gh-abishek), so your normal gh / git login is not
# touched. Create it once with:   $env:GH_CONFIG_DIR = "$HOME\.gh-abishek"; gh auth login
# Release notes: dist\release-notes-v<version>.md if it exists, else made from the CHANGELOG.md section of that version.
param(
    [string]$Repo = 'Its-Abishek-01/office-network-kit',
    [string]$GhConfigDir = (Join-Path $env:USERPROFILE '.gh-abishek'),
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
Set-Location $root

function Step([string]$t) { Write-Host ""; Write-Host "== $t" -ForegroundColor Cyan }
function Fail([string]$t) { throw $t }
function Run-Native([scriptblock]$Cmd, [string]$What) {
    $ErrorActionPreference = 'Continue'      # Windows PowerShell 5.1 turns a native command's stderr text into an error otherwise
    $out = & $Cmd 2>&1
    if ($LASTEXITCODE -ne 0) { Fail "$What failed:`n$($out -join "`n")" }
    $out
}

# ---- 0. tools and GitHub login (own config folder)
Step 'Checking tools and GitHub login'
$gh = (Get-Command gh -ErrorAction SilentlyContinue).Source
if (-not $gh) { Fail 'GitHub CLI (gh) is not installed.' }
if (-not (Test-Path -LiteralPath $GhConfigDir)) { Fail "No GitHub login found in $GhConfigDir.`nCreate it once:  `$env:GH_CONFIG_DIR = `"$GhConfigDir`"; gh auth login" }
$env:GH_CONFIG_DIR = $GhConfigDir
$owner = $Repo.Split('/')[0]
$who = (Run-Native { & $gh api user -q .login } 'gh login check') | Select-Object -First 1
if ($who -ne $owner) { Fail "gh in $GhConfigDir is signed in as '$who', but $Repo belongs to '$owner'." }
$perm = (Run-Native { & $gh repo view $Repo --json viewerPermission -q .viewerPermission } 'permission check') | Select-Object -First 1
if ($perm -notin 'ADMIN', 'MAINTAIN', 'WRITE') { Fail "'$who' has only $perm access to $Repo." }
Write-Host "  Signed in as $who ($perm on $Repo)"

# ---- 1. what are we releasing
Step 'Checking the commit'
if (git status --porcelain) { Fail 'There are uncommitted changes. Commit them first - a release is built from the last commit.' }
$branch = (git rev-parse --abbrev-ref HEAD).Trim()
if ($branch -ne 'main') { Fail "You are on '$branch'. Releases are made from main." }
$ps1Text = git show HEAD:messenger/OfficeMessenger.ps1 | Out-String
$version = [regex]::Match($ps1Text, "(?m)^\`$AppVersion\s*=\s*'([0-9.]+)'").Groups[1].Value
if (-not $version) { Fail 'Could not read $AppVersion from messenger/OfficeMessenger.ps1' }
$tag = "v$version"
$null = git fetch origin --tags --quiet
if (git tag -l $tag | Where-Object { $_ }) {
    $tagCommit = (git rev-list -n 1 $tag).Trim()
    if ($tagCommit -ne (git rev-parse HEAD).Trim()) { Fail "Tag $tag already exists on a different commit. Bump `$AppVersion first." }
}
$ErrorActionPreference = 'Continue'
$null = & $gh release view $tag --repo $Repo 2>&1
$exists = $LASTEXITCODE -eq 0
$ErrorActionPreference = 'Stop'
if ($exists) { Fail "Release $tag already exists on GitHub. Bump `$AppVersion (and CHANGELOG.md) for a new version." }
$latest = (Run-Native { & $gh release view --repo $Repo --json tagName -q .tagName } 'latest release lookup') | Select-Object -First 1
if ($latest -and ([version]$version -le [version]($latest -replace '^v', ''))) { Fail "v$version is not newer than the latest release ($latest) - office PCs would not offer it as an update." }
Write-Host "  Releasing $tag from $((git rev-parse --short HEAD).Trim()) (latest on GitHub: $latest)"

# ---- 2. release notes
Step 'Release notes'
New-Item -ItemType Directory -Force (Join-Path $root 'dist') | Out-Null
$notes = Join-Path $root "dist\release-notes-$tag.md"
if (Test-Path -LiteralPath $notes) { Write-Host "  Using $notes" }
else {
    $cl = [IO.File]::ReadAllText((Join-Path $root 'CHANGELOG.md'))
    $m = [regex]::Match($cl, "(?ms)^## $([regex]::Escape($tag))\s*\r?\n(.*?)(?=^## |\z)")
    if (-not $m.Success) { Fail "No notes: dist\release-notes-$tag.md is missing and CHANGELOG.md has no '## $tag' section." }
    $body = "## Download`n`n**[office-network-kit-$tag.zip](https://github.com/$Repo/releases/download/$tag/office-network-kit-$tag.zip)**`n`n" + $m.Groups[1].Value.Trim() + "`n`nSee [CHANGELOG.md](https://github.com/$Repo/blob/main/CHANGELOG.md) for details.`n"
    [IO.File]::WriteAllText($notes, $body, (New-Object Text.UTF8Encoding($false)))
    Write-Host "  Made $notes from CHANGELOG.md"
}

# ---- 3. build + sign
Step 'Building and signing'
& (Join-Path $PSScriptRoot 'Build-Release.ps1') -Repo $Repo | Out-Null
if (-not $?) { Fail 'Build-Release.ps1 failed.' }
$zip = Join-Path $root "dist\office-network-kit-$tag.zip"
if (-not (Test-Path -LiteralPath $zip)) { Fail "Expected $zip was not built." }
$localHash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
Write-Host "  $zip"
Write-Host "  SHA-256 $localHash"

if ($DryRun) { Write-Host ""; Write-Host "Dry run: everything checks out and the zip is built. Nothing was pushed or published." -ForegroundColor Green; return }

# ---- 4. push main + tag (credentials from gh, for this one command only; global git settings are not changed)
Step 'Pushing main and the tag'
if (-not (git tag -l $tag | Where-Object { $_ })) { git tag $tag }
$env:GIT_CONFIG_COUNT = '2'
$env:GIT_CONFIG_KEY_0 = 'credential.helper'; $env:GIT_CONFIG_VALUE_0 = ''
$env:GIT_CONFIG_KEY_1 = 'credential.helper'; $env:GIT_CONFIG_VALUE_1 = "!`"$gh`" auth git-credential"
try { $null = Run-Native { git push origin main $tag } 'git push' }
finally { Remove-Item Env:GIT_CONFIG_COUNT, Env:GIT_CONFIG_KEY_0, Env:GIT_CONFIG_VALUE_0, Env:GIT_CONFIG_KEY_1, Env:GIT_CONFIG_VALUE_1 -ErrorAction SilentlyContinue }
Write-Host '  Pushed.'

# ---- 5. publish (not a draft, marked Latest: the in-app update check reads /releases/latest)
Step 'Publishing the release'
$null = Run-Native { & $gh release create $tag $zip --repo $Repo --target main --title $tag --notes-file $notes --latest } 'gh release create'

# ---- 6. verify what people will actually download
Step 'Verifying the download'
$tmp = Join-Path $env:TEMP "release-check-$tag.zip"
Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/$Repo/releases/latest/download/office-network-kit-$tag.zip" -OutFile $tmp
$remoteHash = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash
Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
if ($remoteHash -ne $localHash) { Fail "The file on GitHub does not match the local build!`n  local  $localHash`n  GitHub $remoteHash" }

Write-Host ""
Write-Host "Published $tag - the download matches the signed build." -ForegroundColor Green
Write-Host "  Release: https://github.com/$Repo/releases/tag/$tag"
Write-Host "  Install: https://github.com/$Repo/releases/latest"
Write-Host "  PCs on v1.3.0+ will offer the Update button within a day."
