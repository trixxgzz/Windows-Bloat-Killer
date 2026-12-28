# Windows Bloat Killer

A single PowerShell script with a dark window for removing Microsoft bloat and unwanted Store apps. It is not an .exe.

It works in Windows PowerShell 5.1 and PowerShell 7, both as a local file and when piped from the web.

## Run from the web

Open PowerShell and run:

```powershell
irm https://raw.githubusercontent.com/trixxgzz/Windows-Bloat-Killer/main/WindowsBloatKiller.ps1 | iex
```

That one-liner works after this script is published to the `trixxgzz/Windows-Bloat-Killer` repo on the `main` branch.

## Run a downloaded file

```powershell
powershell -ExecutionPolicy Bypass -File .\WindowsBloatKiller.ps1
```

## Administrator

You do not need Administrator to uninstall apps for your own user.

Start PowerShell as Administrator if you want to:

- Also remove provisioned packages, which stops Windows from installing those apps for new users
- Remove apps for all users

Without Administrator, those two options stay off.

If you run as Administrator but leave **Remove for all users** unchecked, removal only affects your user account. Apps that are still installed for other users stay on those accounts, and the log reports a warning.

## What it will not touch

Critical packages stay hidden and are blocked again right before removal. That includes the Microsoft Store, winget (`Microsoft.DesktopAppInstaller`), VCLibs, UI XAML, .NET Native, Windows App Runtime, Windows Security, the shell, Start menu, Settings, sign-in components, WebView2, and media codecs.

Framework packages, packages marked non-removable, and system-signed packages that are not known removable apps are hidden too.

## Categories

- **Recommended Bloat**: common extras such as Clipchamp, News, Weather, Solitaire, Cortana, Teams, Copilot, and similar apps. **Select Recommended** checks only this group.
- **Microsoft Apps**: useful apps such as Calculator, Photos, Paint, Notepad, Snipping Tool, the Xbox app, and Game Bar. These are never selected automatically.
- **Other Store Apps**: other removable Store or OEM apps, such as Spotify or a manufacturer companion app.

## View mode

The **Show** toggle in the filter bar defaults to **Installed Only**, which lists apps currently present on the PC.

Switch to **All Microsoft Apps** to also list cataloged Recommended Bloat and Microsoft Apps that are no longer installed. Those rows show **Removed**, are dimmed, and cannot be selected for uninstall. Apps that are provisioned but not installed for the current user show **Provisioned Only** and can still be selected. Search and the category tabs work in both views. Seeing **Provisioned Only** requires Administrator, because provisioned packages are only scanned with elevation.

## Notes

Removal cannot be undone from this tool. Apps can be reinstalled later from the Microsoft Store.

The window needs an STA thread. Windows PowerShell uses STA by default. If a session is MTA and the script was started from a file, it relaunches itself in STA, including when the script path contains spaces. If it was piped in, it prints a short message instead.
