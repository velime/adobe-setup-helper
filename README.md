# PhotoshopNoHands

One file. One double-click. Unattended installer + patcher for **Adobe Photoshop (Windows)** — any version in Adobe's public manifest, including the latest.

```
PhotoshopNoHands.cmd
```

No dialogs, no clicks, no account, no Creative Cloud required.

---

## ⚠️ Disclaimer

This project is provided **for educational and research purposes only**, in the spirit of the
GenP community tools it builds upon. Using it to run Adobe software without a licence may
violate Adobe's Terms of Service and your local law. You use it at your own risk. There is
no warranty of any kind, no support, and the authors are not affiliated with Adobe.

The script downloads Adobe's own official installers from Adobe's CDN and applies community
binary patches (from GenP-Auto / GenP) to the installed application.

---

## Requirements

- Windows 10 / 11 x64, PowerShell 5.1 (built-in)
- Administrator rights (the script self-elevates and shows one UAC prompt)
- Internet access
- Free disk space: ~11 GB for the download cache + the installed application (~5 GB)
- A build of Photoshop that has a matching patch profile in GenP-Auto (see table below)

---

## Quick start

Double-click **`PhotoshopNoHands.cmd`** (or right-click → Run as administrator).

It will:

1. read the Adobe product manifest and pick the newest Photoshop version that has an exact patch profile (currently **28.0.1**, build 28.0.1.8);
2. download that version's packages and its dependencies (ACR, CCXP, LIBS, …) from `ccmdls.adobe.com`, write `application.json` / `driver.xml`, and stage Adobe's `Set-up.exe` + `packages` + `resources`;
3. run `Set-up.exe --silent=1` — fully unattended;
4. apply the exact-build GenP-Auto patch profile to `Photoshop.exe` (original saved as `Photoshop.exe.bak`);
5. clear Adobe's per-user licence caches and launch Photoshop.

Everything is logged to `C:\ProgramData\PhotoshopNoHands\ps_nohands.log`.

### Choosing a Photoshop version

```powershell
# list everything in the manifest with build number and profile status
.\PhotoshopNoHands.ps1 -ListVersions

# install the newest version with an exact patch profile (default)
.\PhotoshopNoHands.ps1

# install a specific version from the manifest
.\PhotoshopNoHands.ps1 -Version 27.11.2
.\PhotoshopNoHands.ps1 -Version 28.0.1

# pick from an interactive menu
.\PhotoshopNoHands.ps1 -Version choose

# newest in the manifest regardless of patch profile (28.1 at time of writing)
.\PhotoshopNoHands.ps1 -Version latest-all
```

`-ListVersions` output looks like this:

```
  [ 1] 28.1       build=28.1.0.12    profile=generic (unverified)
  [ 2] 28.0.1     build=28.0.1.8     profile=exact 28.0.1.8
  [ 3] 28.0       build=28.0.0.20    profile=exact 28.0.0.20
  [ 4] 27.11.2    build=27.11.2.48   profile=generic (unverified)
  [ 5] 27.11.1    build=27.11.1.21   profile=generic (unverified)
  [ 6] 27.11      build=27.11.0.26   profile=exact 27.11.0.26
  ...
```

`profile=exact` means the GenP-Auto config has a dedicated patch set for that exact build.
`profile=generic (unverified)` means no exact profile exists and the script will fall back to
the generic `photoshop.exe` pattern list — **the app may still show a trial dialog** in that
case; run `-ListVersions` and pick an exact one if you want a known-good result.

### Parameters

| Parameter | Default | Description |
|---|---|---|
| `-Version` | `latest` | Manifest version (`28.0.1`, `27.11.2`), a 4-part build (`28.0.1.8`), `choose`, `latest` (newest with exact profile), `latest-all` (newest in manifest). |
| `-WorkDir` | `C:\ProgramData\PhotoshopNoHands` | Download cache, installer staging, log file. Re-used between runs. |
| `-Language` | `en_US` | Install language passed to `driver.xml`. |
| `-InstallDir` | `C:\Program Files\Adobe` | Adobe install root. |
| `-ListVersions` | — | Print available versions/builds/profile status and exit. |
| `-Force` | — | Reinstall even if the same version is already installed. |
| `-SkipInstall` | — | Download + validate only; do not run `Set-up.exe`. |
| `-SkipPatch` | — | Install only; do not patch. |
| `-NoLaunch` | — | Do not start Photoshop at the end. |

---

## How it works

```
manifest (v6) ──► pick PHSP version ──► application.json for PHSP + dependencies
      │
      ├─► download packages from ccmdls.adobe.com  ──► products/<SAP>/*.zip
      ├─► write products/<SAP>/application.json, products/driver.xml
      ├─► stage Set-up.exe + packages + resources (installer set)
      ├─► Set-up.exe --silent=1
      └─► apply GenP-Auto exact-build profile to Photoshop.exe
          └─► clear per-user licence caches ──► launch
```

The patch profile comes from
[GenP-Auto](https://github.com/painsko/GenP-Auto) (`work/GenP-v4.2.2-UI/config.ini`,
community GenP 4.2.2 build). The installer set (`Set-up.exe` + `packages` + `resources`) is
the one shipped in [TheMythologist/GenP](https://github.com/TheMythologist/GenP).

### Notes

- Every package is size-checked against the manifest and re-downloaded when its size does
  not match (that is how switching versions reuses or replaces the cache automatically).
- Downloads retry with exponential backoff; Adobe's CDN occasionally answers `403` under
  rapid bursts — the script retries and recovers.
- The original `Photoshop.exe` is backed up once to `Photoshop.exe.bak`. Re-running the
  script re-installs first, so the patch is always applied to a clean binary.
- Adobe updates will overwrite the patch; just run the script again after an update.
- If Adobe's manifest changes (new dependency versions, new Photoshop build), the script
  picks the new values automatically; a brand new Photoshop build only gets a proper patch
  once GenP-Auto ships a profile for it.

---

## Repository layout

```
PhotoshopNoHands.cmd   single-file launcher (embedded script) — what users download
PhotoshopNoHands.ps1   the PowerShell source (self-elevating)
tools/build-cmd.ps1    regenerates the .cmd from the .ps1
.github/workflows/     CI checks (syntax + embedded-script consistency)
```

Build the single-file launcher after editing the `.ps1`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-cmd.ps1
```

---

## Credits

- [GenP-Auto](https://github.com/painsko/GenP-Auto) (painsko) — community GenP 4.2.2 build and its exact-build patch profiles
- [GenP](https://github.com/TheMythologist/GenP) — original GenP and the installer set used here
- Uncia, MP79/MP7909, the GenP/CGP communities — the original work this builds on

## License

[MIT](LICENSE)
