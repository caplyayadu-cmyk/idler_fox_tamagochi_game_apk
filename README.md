# Idler Fox Android releases

This repository contains release instructions and small release metadata only. The Godot sources, player data, signing keys and APK files are excluded. APKs and manifests are GitHub Release attachments.

1. Keep the previous signing key outside both repositories. Increase Android `version/code` and Godot `config/version_code` together. Update the Android version name and add the matching tag to `CHANGELOG.md`.
2. With the Android template installed, build and verify locally from PowerShell 7:

   ```powershell
   .\prepare_release.ps1
   ```

   The builder uses signing environment variables and temporarily adds the updater to the generated Android template. After inspecting the APK and checking the certificate, package and version, it replaces `idlerfox.apk` and generates `latest.json`. Failed builds keep the previous APK. The default build does not contact GitHub.
   The tag defaults to the Android version. The script looks under the Windows profile for Godot and the Android SDK. Override with `-GodotExe` and the process variable `ANDROID_HOME` if needed.
3. Use `adb devices -l` and `adb -s SERIAL install -r idlerfox.apk` on an isolated emulator. Check the installed version, retained progress and journal. From the release directory run these commands to create or resume the draft with the exact files just installed.

   ```powershell
   $tag = 'v' + (Get-Content .\latest.json -Raw | ConvertFrom-Json).version_name
   .\publish_release.ps1 -Tag $tag -UploadDraft
   .\publish_release.ps1 -Tag $tag -VerifyOnly
   ```

   A draft can have an `untagged-...` URL. Its `tagName` is authoritative. Upload mode updates notes and replaces only missing or changed draft files. Repeat that command after an interrupted transfer. No rebuild or manual Git tag is required. Git uses SSH. GitHub Releases uses the authenticated `gh` CLI and requires network access to GitHub API and uploads.
4. Once the draft is reviewed and publication is authorized, run `.\publish_release.ps1 -Tag $tag`. This checks both remote sizes and hashes again, publishes and checks the stable manifest. If the last step times out, repeat with `-VerifyOnly` to check the existing release. Corrections after publication require a new version and tag.

The game checks `https://github.com/caplyayadu-cmyk/idler_fox_tamagochi_game_apk/releases/latest/download/latest.json`. Each manifest points to an APK under its own tag. If the repository moves, update the repository constants in both the Android updater and Godot, plus the release commands.
