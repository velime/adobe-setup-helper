@echo off
rem PhotoshopNoHands.cmd - one-file no-hands installer + patcher for Adobe Photoshop
rem Extracts the embedded PowerShell script to %TEMP% and runs it (the script self-elevates).
setlocal
set "SELF=%~f0"
set "TMP1=%TEMP%\PhotoshopNoHands_%RANDOM%.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw=[IO.File]::ReadAllText('%SELF%'); $i=$raw.LastIndexOf('###PSBEGIN###'); if($i -lt 0){exit 1}; [IO.File]::WriteAllText('%TMP1%',$raw.Substring($i+14),[Text.UTF8Encoding]::new($false))"
if not exist "%TMP1%" (echo failed to extract script & pause & exit /b 1)
powershell -NoProfile -ExecutionPolicy Bypass -File "%TMP1%" %*
exit /b
###PSBEGIN###
<#
.SYNOPSIS
    Unattended installer + patcher for Adobe Photoshop (Windows), with version selection.

.DESCRIPTION
    1. Fetches the Adobe product manifest and lists available Photoshop versions.
    2. Picks the requested version (default: latest version that has an exact
       GenP-Auto patch profile), resolves its dependencies.
    3. Downloads the offline packages from Adobe's own CDN, writes
       application.json + driver.xml, and stages Adobe's Set-up.exe +
       packages + resources (the installer set).
    4. Runs  Set-up.exe --silent=1  -- no dialogs, no clicks.
    5. Applies the GenP-Auto (GenP 4.2.2) exact-build patch profile to
       Photoshop.exe (original kept as Photoshop.exe.bak).
    6. Clears Adobe's per-user license caches and launches Photoshop.

    The script self-elevates. Examples:
        powershell -NoProfile -ExecutionPolicy Bypass -File .\PhotoshopNoHands.ps1
        ... -Version 27.11.2
        ... -Version choose
        ... -ListVersions
        ... -Version latest-all -SkipPatch

    Parameters:
        -WorkDir <dir>     working/cache directory (default C:\ProgramData\PhotoshopNoHands)
        -Version <v>       manifest version (e.g. 28.0.1, 27.11.2), a 4-part build
                           (e.g. 28.0.1.8), "choose", "latest" (default: newest
                           version with an exact patch profile) or "latest-all"
                           (newest version in the manifest, even without a profile).
        -Language <loc>    install language (default en_US)
        -InstallDir <dir>  Adobe install root (default C:\Program Files\Adobe)
        -ListVersions      print available versions / builds / profile status and exit
        -Force             reinstall even if the same version is already installed
        -SkipInstall       stop after download/validation (do not run Set-up.exe)
        -SkipPatch         install only, do not patch
        -NoLaunch          do not start Photoshop at the end
#>
param(
    [string]$WorkDir = "$env:ProgramData\PhotoshopNoHands",
    [string]$Version = "latest",
    [string]$Language = "en_US",
    [string]$InstallDir = "C:\Program Files\Adobe",
    [switch]$ListVersions,
    [switch]$Force,
    [switch]$SkipInstall,
    [switch]$SkipPatch,
    [switch]$NoLaunch
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# --------------------------------------------------------------------------
# self-elevate
# --------------------------------------------------------------------------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $argList = @('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$PSCommandPath`"",
                 '-WorkDir',"`"$WorkDir`"",'-Version',"`"$Version`"",'-Language',"`"$Language`"",'-InstallDir',"`"$InstallDir`"")
    if ($ListVersions) { $argList += '-ListVersions' }
    if ($Force) { $argList += '-Force' }
    if ($SkipInstall) { $argList += '-SkipInstall' }
    if ($SkipPatch) { $argList += '-SkipPatch' }
    if ($NoLaunch) { $argList += '-NoLaunch' }
    Write-Host "Requesting administrator rights..."
    Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs -ArgumentList $argList | Out-Null
    exit 0
}

New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$LogFile = Join-Path $WorkDir 'ps_nohands.log'
function Log([string]$msg) {
    $line = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $msg
    Write-Host $line
    try { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 } catch { }
}
Log "=== Photoshop no-hands started ($env:COMPUTERNAME), requested version '$Version' ==="

$productRoot = Join-Path $WorkDir 'products'
New-Item -ItemType Directory -Force -Path $productRoot | Out-Null

$manifestUrl = 'https://prod-rel-ffc-ccm.oobesaas.adobe.com/adobe-ffc-external/core/v6/products/all?_type=xml&channel=ccm&channel=sti&platform=win64,win32&productType=Desktop'
$appsUrl     = 'https://cdn-ffc.oobesaas.adobe.com/core/v3/applications'
$cdnBase     = 'https://ccmdls.adobe.com'
$installerZipUrl = 'https://media.githubusercontent.com/media/TheMythologist/GenP/main/v4.2.1-hotfix/GenP/resources/mitmproxy/installer.zip'
$installerZipSize = 186799723
$genpConfigUrls = @(
    'https://raw.githubusercontent.com/painsko/GenP-Auto/main/work/GenP-v4.2.2-UI/config.ini',
    'https://cdn.jsdelivr.net/gh/painsko/GenP-Auto@main/work/GenP-v4.2.2-UI/config.ini'
)
$reqHeaders = @{
    'X-Adobe-App-Id' = 'accc-apps-panel-desktop'
    'User-Agent'     = 'Adobe Application Manager 2.0'
    'X-Api-Key'      = 'CC_HD_ESD_1_0'
    'Accept-Encoding'= 'gzip, deflate'
}
function Download-AdobeFile {
    param([string]$Url, [string]$Destination, [int64]$ExpectedSize, [string]$Label)
    $tmp = $Destination + '.part'
    $attempts = 6
    for ($try = 1; $try -le $attempts; $try++) {
        $client = $null
        try {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            $client = New-Object System.Net.WebClient
            $client.Headers.Add('User-Agent','Creative Cloud')
            $client.Headers.Add('Accept-Encoding','identity')
            $client.DownloadFile($Url, $tmp)
            $got = (Get-Item -LiteralPath $tmp).Length
            if ($ExpectedSize -gt 0 -and $got -ne $ExpectedSize) { throw "size mismatch ($got != $ExpectedSize)" }
            Move-Item -LiteralPath $tmp -Destination $Destination -Force
            $client.Dispose()
            return $got
        } catch {
            if ($client) { try { $client.Dispose() } catch { } }
            Log ("  retry {0}/{1} {2}: {3}" -f $try, $attempts, $Label, $_.Exception.Message)
            $wait = [Math]::Min(60, [int](5 * [Math]::Pow(2, $try - 1)))
            Start-Sleep -Seconds $wait
        }
    }
    return $null
}

# --------------------------------------------------------------------------
# helper: GenP-Auto patch config
# --------------------------------------------------------------------------
$genpConfigPath = Join-Path $WorkDir 'genp-auto-config.ini'
$script:patches = @{}
$script:custom = @{}
function Get-GenpConfig {
    foreach ($u in $genpConfigUrls) {
        try {
            if (-not (Test-Path -LiteralPath $genpConfigPath) -or ((Get-Item -LiteralPath $genpConfigPath).Length -lt 5000)) {
                Download-AdobeFile -Url $u -Destination $genpConfigPath -ExpectedSize 0 -Label 'GenP config' | Out-Null
            }
            if ((Get-Item -LiteralPath $genpConfigPath).Length -gt 5000) { break }
        } catch { Log "GenP config download failed from $u : $($_.Exception.Message)" }
    }
    if (-not (Test-Path -LiteralPath $genpConfigPath)) { return $false }
    $section = ''
    foreach ($line in Get-Content -LiteralPath $genpConfigPath -Encoding UTF8) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith(';') -or $t.StartsWith('#')) { continue }
        if ($t -match '^\[(.+)\]$') { $section = $Matches[1].ToLower(); continue }
        $eq = $t.IndexOf('=')
        if ($eq -lt 1) { continue }
        $k = $t.Substring(0,$eq).Trim().Trim('"').ToLower()
        $v = $t.Substring($eq+1).Trim().Trim('"')
        if ($section -eq 'patches') { $script:patches[$k] = $v }
        elseif ($section -eq 'custompatterns') { $script:custom[$k] = $v }
    }
    return $true
}
$haveConfig = Get-GenpConfig
if (-not $haveConfig) { Log "WARN: GenP-Auto config not available - profile detection disabled" }

function Get-ExactProfileKey([string]$build) {
    $k = "photoshop.exe|$build"
    if ($script:custom.ContainsKey($k)) { return $k }
    return $null
}

# --------------------------------------------------------------------------
# manifest + Photoshop entries
# --------------------------------------------------------------------------
Log "Fetching Adobe product manifest..."
$resp = Invoke-WebRequest -Uri $manifestUrl -Headers $reqHeaders -UseBasicParsing -TimeoutSec 120
[xml]$doc = $resp.Content
$allProducts = @($doc.response.channels.channel | ForEach-Object { $_.products.product })
$phspEntries = @($allProducts | Where-Object { $_.id -eq 'PHSP' } | Sort-Object { [version]$_.version } -Descending)
if ($phspEntries.Count -eq 0) { throw "PHSP not found in manifest" }

function Get-Platform($entry) {
    return ($entry.platforms.platform | Where-Object { $_.id -eq 'win64' } | Select-Object -First 1)
}

function Get-ProductJson([string]$guid) {
    $h = $reqHeaders.Clone()
    $h['x-adobe-build-guid'] = $guid
    for ($try = 1; $try -le 3; $try++) {
        try {
            $r = Invoke-WebRequest -Uri $appsUrl -Headers $h -UseBasicParsing -TimeoutSec 120
            return ($r.Content | ConvertFrom-Json)
        } catch {
            Start-Sleep -Seconds (2 * $try)
        }
    }
    throw "application.json request failed for buildGuid $guid"
}

function Get-FullBuild($entry) {
    $plat = Get-Platform $entry
    if (-not $plat) { return $null }
    try {
        $aj = Get-ProductJson $plat.languageSet.buildGuid
        $firstPath = [string]@($aj.Packages.Package)[0].Path
        $seg = ($firstPath -split '/') | Where-Object { $_ -match '^\d+(\.\d+){2,3}$' } | Select-Object -First 1
        if ($seg) { return [string]$seg }
    } catch { }
    return $null
}

# build versions table (version -> entry, build)
$versionTable = @()
foreach ($e in $phspEntries) {
    $b = $null
    if ($haveConfig) { $b = Get-FullBuild $e }
    $versionTable += [pscustomobject]@{ Version = [string]$e.version; Entry = $e; Build = $b }
}

if ($ListVersions) {
    Log "Available Photoshop versions (newest first):"
    $i = 0
    foreach ($row in $versionTable) {
        $i++
        $prof = if (-not $haveConfig) { 'config n/a' }
                elseif ($row.Build -and $script:custom.ContainsKey("photoshop.exe|$($row.Build)")) { 'exact ' + $row.Build }
                elseif ($script:custom.ContainsKey("photoshop.exe|$($row.Version)")) { 'exact ' + $row.Version }
                else { 'generic (unverified)' }
        Write-Host ("  [{0,2}] {1,-10} build={2,-12} profile={3}" -f $i, $row.Version, $row.Build, $prof)
    }
    exit 0
}

# --------------------------------------------------------------------------
# version selection
# --------------------------------------------------------------------------
function Resolve-Selection {
    param([string]$want)
    $w = $want.Trim().ToLower()
    if ($w -eq '' -or $w -eq 'latest') {
        # newest manifest version that has an exact patch profile
        if ($haveConfig) {
            foreach ($row in $versionTable) {
                if ($row.Build -and $script:custom.ContainsKey("photoshop.exe|$($row.Build)")) { return $row }
            }
            foreach ($row in $versionTable) {
                if ($script:custom.ContainsKey("photoshop.exe|$($row.Version)")) { return $row }
            }
            Log "WARN: no version with an exact patch profile found - picking newest manifest version"
        }
        return $versionTable[0]
    }
    if ($w -eq 'latest-all' -or $w -eq 'newest') { return $versionTable[0] }
    if ($w -eq 'choose' -or $w -eq 'menu') {
        Write-Host ""
        Write-Host "Available Photoshop versions:"
        $i = 0
        foreach ($row in $versionTable) {
            $i++
            $prof = if ($row.Build -and $haveConfig -and $script:custom.ContainsKey("photoshop.exe|$($row.Build)")) { 'exact profile' }
                    elseif ($haveConfig -and $script:custom.ContainsKey("photoshop.exe|$($row.Version)")) { 'exact profile' }
                    else { 'no exact profile' }
            Write-Host ("  [{0,2}] {1,-10} build={2,-12} {3}" -f $i, $row.Version, $row.Build, $prof)
        }
        $ans = Read-Host "Enter number or version (empty = latest patched)"
        if ([string]::IsNullOrWhiteSpace($ans)) { return (Resolve-Selection 'latest') }
        $ans = $ans.Trim()
        if ($ans -match '^\d+$' -and [int]$ans -ge 1 -and [int]$ans -le $versionTable.Count) { return $versionTable[[int]$ans - 1] }
        foreach ($row in $versionTable) { if ($row.Version -eq $ans) { return $row } }
        throw "No such version: $ans (use -ListVersions to see all)"
    }
    foreach ($row in $versionTable) { if ($row.Version -eq $w) { return $row } }
    # maybe a 4-part build number
    foreach ($row in $versionTable) { if ($row.Build -and $row.Build.ToLower() -eq $w) { return $row } }
    # builds may be null when the config was unavailable; resolve on demand
    foreach ($row in $versionTable) {
        if ($row.Build) { continue }
        $b = Get-FullBuild $row.Entry
        $row.Build = $b
        if ($b -and $b.ToLower() -eq $w) { return $row }
    }
    throw "Version '$want' not found. Run with -ListVersions to see available versions."
}

$selected = Resolve-Selection $Version
$phspVersion = $selected.Version
$best = $selected.Entry
$plat = Get-Platform $best
if (-not $plat) { throw "win64 platform not found for Photoshop $phspVersion" }
$phspGuid = $plat.languageSet.buildGuid
if (-not $selected.Build) { $selected.Build = Get-FullBuild $best }
Log "Selected Photoshop: manifest version $phspVersion (buildGuid $phspGuid, build $($selected.Build))"

# dependencies: sapCode -> baseVersion
$targets = @()
$targets += @{ sap = 'PHSP'; version = $phspVersion; guid = $phspGuid }
$deps = @($plat.languageSet.dependencies.dependency)
foreach ($d in $deps) {
    $guid = $null
    foreach ($prod in $allProducts) {
        if ($prod.id -ne $d.sapCode) { continue }
        foreach ($pf in $prod.platforms.platform) {
            $ls = $pf.languageSet
            if ($ls -and ($ls.baseVersion -eq $d.baseVersion)) { $guid = $ls.buildGuid; break }
        }
        if ($guid) { break }
    }
    if ($guid) {
        $targets += @{ sap = $d.sapCode; version = $d.baseVersion; guid = $guid }
    } else {
        Log "WARN dependency $($d.sapCode) $($d.baseVersion) not resolved in manifest - skipped"
    }
}
Log "Products to download: $($targets.Count)"

# --------------------------------------------------------------------------
# application.json per product (always refreshed - it differs per version)
# --------------------------------------------------------------------------
$appJson = @{}
$pkgCount = 0
foreach ($t in $targets) {
    $dir = Join-Path $productRoot $t.sap
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $aj = Get-ProductJson $t.guid
    $ajPath = Join-Path $dir 'application.json'
    [IO.File]::WriteAllText($ajPath, ($aj | ConvertTo-Json -Depth 100), [Text.Encoding]::UTF8)
    $appJson[$t.sap] = $aj
    $pkgCount += @($aj.Packages.Package).Count
}
Log "application.json ready, packages in manifests: $pkgCount"

# full build version e.g. 28.0.1.8 from first PHSP package path: /AdobeProducts/PHSP/28.0.1.8/win64/...
$fullVersion = $phspVersion
try {
    $firstPath = [string]@($appJson['PHSP'].Packages.Package)[0].Path
    $seg = ($firstPath -split '/') | Where-Object { $_ -match '^\d+(\.\d+){2,3}$' } | Select-Object -First 1
    if ($seg) { $fullVersion = [string]$seg }
} catch { }
Log "Full Photoshop build: $fullVersion"

# --------------------------------------------------------------------------
# download packages (skip files already present with expected size)
# --------------------------------------------------------------------------
$downloaded = 0; $skipped = 0; $failed = @()
foreach ($t in $targets) {
    $dir = Join-Path $productRoot $t.sap
    foreach ($pkg in @($appJson[$t.sap].Packages.Package)) {
        $path = [string]$pkg.Path
        if (-not $path) { continue }
        $name = ($path -split '\?')[0]
        $name = $name.Substring($name.LastIndexOf('/') + 1)
        if (-not $name) { continue }
        $dest = Join-Path $dir $name
        $want = [int64]$pkg.DownloadSize
        if ((Test-Path -LiteralPath $dest) -and ($want -gt 0) -and ((Get-Item -LiteralPath $dest).Length -eq $want)) { $skipped++; continue }
        $url = $cdnBase + $path
        $got = Download-AdobeFile -Url $url -Destination $dest -ExpectedSize $want -Label $name
        if ($null -ne $got) {
            $downloaded++
            Log ("  got {0,-5} {1,-50} {2:N1} MB" -f $t.sap, $name, ($got / 1MB))
        } else {
            $failed += "$($t.sap)/$name"
        }
    }
}
Log "Packages: downloaded=$downloaded skipped=$skipped failed=$($failed.Count)"
if ($failed.Count -gt 0) { throw ("Package download failed: " + ($failed -join ', ')) }

# --------------------------------------------------------------------------
# installer set (Set-up.exe + packages + resources)
# --------------------------------------------------------------------------
$needInstallerSet = -not ((Test-Path (Join-Path $WorkDir 'Set-up.exe')) -and (Test-Path (Join-Path $WorkDir 'packages')) -and (Test-Path (Join-Path $WorkDir 'resources')))
if ($needInstallerSet) {
    $zip = Join-Path $WorkDir 'installer.zip'
    if (-not ((Test-Path $zip) -and ((Get-Item $zip).Length -eq $installerZipSize))) {
        Log "Downloading Adobe installer set (~178 MB)..."
        Download-AdobeFile -Url $installerZipUrl -Destination $zip -ExpectedSize $installerZipSize -Label 'installer.zip' | Out-Null
    }
    Log "Extracting installer set..."
    $tmpEx = Join-Path $WorkDir '_installer_extract'
    if (Test-Path $tmpEx) { Remove-Item -Recurse -Force $tmpEx }
    Expand-Archive -LiteralPath $zip -DestinationPath $tmpEx -Force
    $inner = Join-Path $tmpEx 'installer'
    foreach ($n in 'Set-up.exe','packages','resources') {
        $src = Join-Path $inner $n
        if (Test-Path $src) {
            $dst = Join-Path $WorkDir $n
            if (Test-Path $dst) { Remove-Item -Recurse -Force $dst }
            Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
        }
    }
    Remove-Item -Recurse -Force $tmpEx
}
if (-not (Test-Path (Join-Path $WorkDir 'Set-up.exe'))) { throw "Set-up.exe not found in $WorkDir" }
Log "Installer set ready."

# --------------------------------------------------------------------------
# driver.xml
# --------------------------------------------------------------------------
$depXml = ''
foreach ($d in $deps) {
    $depXml += "         <Dependency>`r`n"
    $depXml += "                <SAPCode>$($d.sapCode)</SAPCode>`r`n"
    $depXml += "                <BaseVersion>$($d.baseVersion)</BaseVersion>`r`n"
    $depXml += "                <EsdDirectory>./$($d.sapCode)</EsdDirectory>`r`n"
    $depXml += "            </Dependency>`r`n"
}
$driverXml = @"
<DriverInfo>
    <ProductInfo>
        <Name>Adobe Photoshop</Name>
        <SAPCode>PHSP</SAPCode>
        <CodexVersion>$phspVersion</CodexVersion>
        <Platform>win64</Platform>
        <EsdDirectory>./PHSP</EsdDirectory>
        <Dependencies>
$depXml        </Dependencies>
    </ProductInfo>
    <RequestInfo>
        <InstallDir>$InstallDir</InstallDir>
        <InstallLanguage>$Language</InstallLanguage>
    </RequestInfo>
</DriverInfo>
"@
[IO.File]::WriteAllText((Join-Path $productRoot 'driver.xml'), $driverXml, [Text.Encoding]::UTF8)
Log "driver.xml written."

# --------------------------------------------------------------------------
# silent install
# --------------------------------------------------------------------------
if ($SkipInstall) {
    Log "-SkipInstall given: stopping after download/validation."
    exit 0
}

# close Adobe apps that could lock files
Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'Photoshop|Creative Cloud|CCXProcess|AdobeIPCBroker|Adobe Desktop Service|CoreSync' } | ForEach-Object { try { $_.Kill() } catch { } }
$setup = Join-Path $WorkDir 'Set-up.exe'
Log "Running Adobe installer silently (this can take several minutes)..."
$p = Start-Process -FilePath $setup -ArgumentList '--silent=1' -WorkingDirectory $WorkDir -PassThru
$deadline = (Get-Date).AddMinutes(45)
while (-not $p.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 5 }
if (-not $p.HasExited) { Log "WARN installer still running after 45 min"; }
else { Log "Installer exited with code $($p.ExitCode)" }

$psDir = Get-ChildItem -LiteralPath $InstallDir -Directory -ErrorAction SilentlyContinue |
         Where-Object { $_.Name -match '^Adobe Photoshop' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $psDir) { throw "Photoshop install directory not found in $InstallDir" }
$psExe = Join-Path $psDir.FullName 'Photoshop.exe'
if (-not (Test-Path -LiteralPath $psExe)) { throw "Photoshop.exe not found at $psExe" }
Log "Installed: $psExe"

# --------------------------------------------------------------------------
# patch with the GenP-Auto exact-build profile (or a documented fallback)
# --------------------------------------------------------------------------
if ($SkipPatch) { Log "-SkipPatch given: not patching."; exit 0 }
if (-not $haveConfig) { throw "GenP-Auto config.ini is required for patching" }

$names = $null; $profileDesc = $null
$keyFull = "photoshop.exe|$fullVersion"
$keyShort = "photoshop.exe|$phspVersion"
if ($script:custom.ContainsKey($keyFull)) { $names = $script:custom[$keyFull]; $profileDesc = "exact build $fullVersion" }
elseif ($script:custom.ContainsKey($keyShort)) { $names = $script:custom[$keyShort]; $profileDesc = "exact version $phspVersion" }
elseif ($script:custom.ContainsKey('photoshop.exe')) {
    $names = $script:custom['photoshop.exe']
    $profileDesc = "GENERIC fallback (unverified for $fullVersion)"
    Log "WARN: no exact patch profile for Photoshop $fullVersion; falling back to the generic photoshop.exe profile."
    Log "WARN: the generic profile may be insufficient for this build; the app may still show a trial dialog."
}
if (-not $names) { throw "No Photoshop pattern profile found in GenP config for $fullVersion" }
$list = @($names -split ',' | ForEach-Object { $_.Trim().Trim('"') } | Where-Object { $_ })
Log "Patch profile ($profileDesc): $($list.Count) patterns: $($list -join ', ')"

Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.IO;
using System.Collections.Generic;

public static class GPatcher
{
    static void Parse(string hex, out byte[] bytes, out bool[] wild)
    {
        hex = hex.Trim().Trim('"');
        int n = hex.Length / 2;
        bytes = new byte[n]; wild = new bool[n];
        for (int i = 0; i < n; i++)
        {
            string p = hex.Substring(i * 2, 2);
            if (p == "??" || p[0] == '?' || p[1] == '?') { wild[i] = true; bytes[i] = 0; }
            else { bytes[i] = Convert.ToByte(p, 16); wild[i] = false; }
        }
    }

    static List<int> FindAll(byte[] data, byte[] pat, bool[] wild)
    {
        var res = new List<int>();
        int m = pat.Length; int first = -1;
        for (int i = 0; i < m; i++) if (!wild[i]) { first = i; break; }
        if (first < 0) return res;
        byte fb = pat[first];
        int n = data.Length;
        for (int i = first; i <= n - m + first; i++)
        {
            if (data[i] != fb) continue;
            int start = i - first;
            bool ok = true;
            for (int j = 0; j < m; j++)
            {
                if (!wild[j] && data[start + j] != pat[j]) { ok = false; break; }
            }
            if (ok) { res.Add(start); i = start + m - 1; }
        }
        return res;
    }

    public static string PatchAll(string path, string[] flatPairs)
    {
        var sb = new StringBuilder();
        byte[] data = File.ReadAllBytes(path);
        string bak = path + ".bak";
        if (!File.Exists(bak)) File.Copy(path, bak);
        for (int p = 0; p + 1 < flatPairs.Length; p += 2)
        {
            byte[] sp, rp; bool[] sw, rw;
            Parse(flatPairs[p], out sp, out sw);
            Parse(flatPairs[p + 1], out rp, out rw);
            if (sp.Length != rp.Length) { sb.AppendLine("SKIP length mismatch"); continue; }
            var hits = FindAll(data, sp, sw);
            foreach (int pos in hits)
            {
                for (int j = 0; j < rp.Length; j++)
                {
                    if (rw[j]) continue;
                    data[pos + j] = rp[j];
                }
            }
            sb.AppendLine("ok " + hits.Count + " match(es)");
        }
        File.WriteAllBytes(path, data);
        return sb.ToString();
    }
}
'@

$flat = New-Object System.Collections.Generic.List[string]
$applied = 0
foreach ($nm in $list) {
    $k = $nm.ToLower()
    if (-not $script:patches.ContainsKey($k)) { Log "WARN pattern '$nm' not defined - skipped"; continue }
    $parts = $script:patches[$k] -split '\|'
    if ($parts.Count -ne 2) { Log "WARN malformed patch '$nm' - skipped"; continue }
    $flat.Add($parts[0]); $flat.Add($parts[1])
    $applied++
}
if ($flat.Count -gt 0) {
    Log "Applying $applied patches to $psExe ..."
    $report = [GPatcher]::PatchAll($psExe, $flat.ToArray())
    Log ($report.Trim())
    Log "Patched. Original kept at $psExe.bak"
} else {
    Log "No applicable patches found."
}

# --------------------------------------------------------------------------
# clear per-user license caches (Adobe rebuilds them)
# --------------------------------------------------------------------------
$cacheDirs = @(
    (Join-Path $env:APPDATA 'Adobe\NGL'),
    (Join-Path $env:APPDATA 'Adobe\OOBE'),
    (Join-Path $env:LOCALAPPDATA 'Adobe\OOBE'),
    (Join-Path $env:LOCALAPPDATA 'Temp\NGL')
)
foreach ($cd in $cacheDirs) { if (Test-Path -LiteralPath $cd) { try { Remove-Item -Recurse -Force $cd -ErrorAction Stop } catch { } } }
Log "License caches cleared."

# --------------------------------------------------------------------------
# done
# --------------------------------------------------------------------------
Log "DONE. Photoshop $fullVersion = $psExe. Log = $LogFile"
if (-not $NoLaunch) {
    Log "Launching Photoshop..."
    Start-Process -FilePath $psExe | Out-Null
    Start-Sleep -Seconds 12
    $alive = Get-Process -Name Photoshop -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -ne '' } | Select-Object -First 1
    if ($alive) { Log "Photoshop is running: $($alive.MainWindowTitle)" }
    else { Log "WARN Photoshop process not visible yet" }
}
exit 0
