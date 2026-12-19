# Changelog

## v2.0.0 (2026-12-19)

Version selection + GitHub-ready repo.

### Added
- `-Version` parameter: manifest version (`28.0.1`, `27.11.2`), 4-part build
  (`28.0.1.8`), `choose` (interactive menu), `latest` (newest version that has an
  exact patch profile, default) or `latest-all` (newest in the manifest).
- `-ListVersions` switch: table of manifest versions, full build numbers and
  patch-profile status (exact / generic fallback).
- Single-file `PhotoshopNoHands.cmd` built from the source by
  `tools/build-cmd.ps1`, GitHub Actions validation workflow, README, LICENSE.

### Changed
- `application.json` is now always refreshed per run so switching versions does
  not reuse stale package metadata.
- Downloader uses a fresh WebClient per file with six retries and exponential
  backoff (5→60 s); Adobe's CDN intermittently returns 403 on rapid bursts.
- Installed build is determined both from the manifest and from the package
  path, and matched against the GenP-Auto exact-version profile; the generic
  fallback is logged as unverified.
- Log file is written to `<WorkDir>\ps_nohands.log`.

## v1.0.0 (2026-12-16)

Initial single-file unattended installer + patcher for the latest Photoshop.

- Adobe v6 manifest → newest PHSP → offline packages + dependencies from
  `ccmdls.adobe.com`.
- `application.json` + `driver.xml` generation, installer-set staging
  (`Set-up.exe`, `packages`, `resources`).
- Silent install via `Set-up.exe --silent=1`.
- GenP-Auto exact-build patch profile applied to `Photoshop.exe` (original kept
  as `Photoshop.exe.bak`).
- Per-user licence cache cleanup, optional launch.
- Verified end-to-end on Photoshop 28.0.1.8 (build 28.0.1.8): silent install,
  7/7 patches matched once each, app starts without the trial dialog.
