# Builds the team VSIX: the language server from the sibling dataflex-lsp
# checkout, the extension itself via the lockfile-pinned npm toolchain.
# Prints the SHA-256 and the exact source commits at the end - copy those
# into the GitHub release notes.
#
# Release builds run from committed initeam state in both repos; the guards
# below enforce that. -SkipChecks is for experimental builds only.

[CmdletBinding()]
param(
    [switch]$SkipChecks
)

$ErrorActionPreference = 'Stop'

$ExtensionRoot = $PSScriptRoot
$ServerRepo = Join-Path (Split-Path $ExtensionRoot -Parent) 'dataflex-lsp'

if (-not (Test-Path (Join-Path $ServerRepo 'Cargo.toml'))) {
    throw "Sibling server checkout not found at $ServerRepo"
}

function Get-RepoStamp([string]$Repo) {
    [pscustomobject]@{
        Branch = git -C $Repo branch --show-current
        Commit = git -C $Repo rev-parse --short HEAD
        Dirty  = [bool](git -C $Repo status --porcelain)
    }
}

$serverStamp = Get-RepoStamp $ServerRepo
$extensionStamp = Get-RepoStamp $ExtensionRoot

if (-not $SkipChecks) {
    foreach ($entry in @{ Repo = $ServerRepo; Stamp = $serverStamp },
                       @{ Repo = $ExtensionRoot; Stamp = $extensionStamp }) {
        if ($entry.Stamp.Branch -ne 'initeam') {
            throw "$($entry.Repo) is on '$($entry.Stamp.Branch)', not initeam (-SkipChecks for experimental builds)"
        }
        if ($entry.Stamp.Dirty) {
            throw "$($entry.Repo) has uncommitted changes (-SkipChecks for experimental builds)"
        }
    }
}

Write-Host "Building server (initeam@$($serverStamp.Commit))"
Push-Location $ServerRepo
try {
    cargo build --release --locked --offline
    if ($LASTEXITCODE -ne 0) { throw 'cargo build failed' }
}
finally { Pop-Location }

New-Item -ItemType Directory -Force (Join-Path $ExtensionRoot 'server') | Out-Null
Copy-Item (Join-Path $ServerRepo 'target\release\dataflex-lsp.exe') `
    (Join-Path $ExtensionRoot 'server\dataflex-lsp.exe') -Force

Push-Location $ExtensionRoot
try {
    npm ci --ignore-scripts
    if ($LASTEXITCODE -ne 0) { throw 'npm ci failed' }
    npm audit signatures
    if ($LASTEXITCODE -ne 0) { throw 'npm audit signatures failed' }
    & (Join-Path $ExtensionRoot 'node_modules\.bin\vsce.cmd') package
    if ($LASTEXITCODE -ne 0) { throw 'vsce package failed' }
}
finally { Pop-Location }

$vsix = Get-ChildItem (Join-Path $ExtensionRoot '*.vsix') |
    Sort-Object LastWriteTime | Select-Object -Last 1
$hash = (Get-FileHash $vsix.FullName -Algorithm SHA256).Hash

Write-Host ''
Write-Host "VSIX:      $($vsix.Name) ($([math]::Round($vsix.Length / 1MB, 1)) MB)"
Write-Host "SHA-256:   $hash"
Write-Host "Server:    initeam@$($serverStamp.Commit)"
Write-Host "Extension: initeam@$($extensionStamp.Commit)"
