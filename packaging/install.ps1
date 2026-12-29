# Installs the program reticle on Windows, with Windows PowerShell 5.1 or later.
#   -Version  the release to install, such as 0.1.0 (default: the latest)
#   -Dir      the folder for the program (default: %LOCALAPPDATA%\Programs\reticle)
#   -From     a folder on a server with SHA256SUMS and the archives of a release (default: GitHub)
# It compares the SHA-256 of the archive with SHA256SUMS before it unpacks anything, writes only to the folder
# and needs no administrator.
param([string]$Version, [string]$Dir, [string]$From)

# A scope of its own, because `irm ... | iex` runs this in the session of the user.
& {
    param([string]$Version, [string]$Dir, [string]$From)
    $ErrorActionPreference = 'Stop'
    $releases = 'https://github.com/William-BnCRocks/reticle/releases'

    # Invoke-WebRequest of Windows PowerShell waits for minutes when GitHub answers 404, and then does not know the number.
    function Get-File([string]$Url, [string]$File) {
        $status = & $curl -sSL --proto $protocols --proto-redir $protocols --connect-timeout 30 --speed-limit 1 --speed-time 60 --stderr "$temp\notes" -o $File -w '%{http_code}' $Url
        if ($LASTEXITCODE -ne 0) { throw "reticle: cannot download ${Url}: $([IO.File]::ReadAllText("$temp\notes").Trim())" }
        if ($status -eq '404') {
            throw ("reticle: there is no $Url (404). Either there is no such release, or the repository is private, " +
                'which GitHub answers in the same way. To build the program from its source instead, see the README of the repository.')
        }
        if ($status -ne '200') { throw "reticle: the server answered $status for $Url" }
    }

    $Version = $Version -replace '^v', ''
    if ($Version -notmatch '^[0-9A-Za-z.+-]*$') { throw "reticle: not a version: $Version" }
    $From = $From.TrimEnd('/')
    if ($From -and $From -notmatch '^(https://|http://(127\.0\.0\.1|localhost)[:/])') { throw "reticle: -From needs an https address: $From" }
    if ($From -match '^https?://[^/?#\\]*@') { throw "reticle: -From must not have a user name: $From" }
    $protocols = if ($From -like 'http:*') { '=http,https' } else { '=https' }
    if (-not $Dir) { $Dir = Join-Path $env:LOCALAPPDATA 'Programs\reticle' }
    $cpu = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    $target = switch ($cpu) {
        'AMD64' { 'x86_64-windows' }
        'ARM64' { 'aarch64-windows' }
        default { throw "reticle: there is no program for $cpu; it has to be built from source" }
    }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    if (-not (Test-Path -LiteralPath $curl) -or -not (Test-Path -LiteralPath $tar)) { throw 'reticle: this needs curl.exe and tar.exe, which Windows has since version 1803' }

    try { $Dir = (New-Item -ItemType Directory -Force -Path $Dir).FullName } catch { throw "reticle: cannot write to ${Dir}: $($_.Exception.Message)" }
    $program = Join-Path $Dir 'reticle.exe'
    # In the same folder, so that the program appears there whole or not at all.
    $temp = Join-Path $Dir ('.reticle-install.' + [Guid]::NewGuid().ToString('N'))
    try { $null = New-Item -ItemType Directory -Path $temp } catch { throw "reticle: cannot write to ${Dir}: $($_.Exception.Message)" }
    try {
        $sums = if ($From) { $From } elseif ($Version) { "$releases/download/v$Version" } else { "$releases/latest/download" }
        Get-File "$sums/SHA256SUMS" "$temp\SHA256SUMS"
        # The only archive for this computer, and its version unless one was asked for.
        $wantedVersion = if ($Version) { [regex]::Escape($Version) } else { '[0-9A-Za-z.+-]+' }
        $lines = @([IO.File]::ReadAllLines("$temp\SHA256SUMS") | Where-Object { $_ -cmatch "^[0-9a-f]{64}  reticle-$wantedVersion-$target\.tar\.gz$" })
        if ($lines.Count -ne 1) { throw "reticle: $sums/SHA256SUMS names no archive of $(if ($Version) { $Version } else { 'one version' }) for $target" }
        $wanted, $archive = $lines[0] -split '  '
        $Version = $archive.Substring(8, $archive.Length - 8 - "-$target.tar.gz".Length)
        # Not `latest` any more, which may be another release by now.
        if (-not $From) { $sums = "$releases/download/v$Version" }

        Write-Output "Downloading reticle $Version for $target"
        Get-File "$sums/$archive" "$temp\archive.tar.gz"
        $sha256 = [Security.Cryptography.SHA256]::Create()
        $found = [BitConverter]::ToString($sha256.ComputeHash([IO.File]::ReadAllBytes("$temp\archive.tar.gz"))).Replace('-', '').ToLowerInvariant()
        if ($found -cne $wanted) { throw "reticle: the SHA-256 of $archive is wrong; nothing was installed (wanted $wanted, found $found)" }

        & $tar -xzf "$temp\archive.tar.gz" -C $temp reticle.exe
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath "$temp\reticle.exe" -PathType Leaf)) { throw "reticle: cannot unpack $archive" }
        $null = & "$temp\reticle.exe" version
        if ($LASTEXITCODE -ne 0) { throw 'reticle: the program does not run on this computer; nothing was installed' }
        try { Move-Item -Force -LiteralPath "$temp\reticle.exe" -Destination $program } catch {
            throw "reticle: cannot replace $program; end the programs that use it and try again: $($_.Exception.Message)"
        }
    } finally {
        Remove-Item -Recurse -Force -LiteralPath $temp
    }

    Write-Output "Installed $program"
    if (($env:Path -split ';').TrimEnd('\') -notcontains $Dir.TrimEnd('\')) {
        Write-Output 'This folder is not in PATH. To add it for you, run this and open a new terminal:'
        Write-Output "  [Environment]::SetEnvironmentVariable('Path', [Environment]::GetEnvironmentVariable('Path', 'User') + ';$($Dir.Replace("'", "''"))', 'User')"
    }
    Write-Output 'Try: reticle markdown https://example.org/'
} $Version $Dir $From
