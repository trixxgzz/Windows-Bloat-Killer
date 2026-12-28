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

If you run as Administrator but leave **Remove for all users** unchecked, removal only affects your user account. Apps that are still installed for other users stay on those accounts, show **Other Users**, and the log reports a warning.

Without Administrator, removal only affects your user account. Windows can still put a provisioned inbox app back later unless you run as Administrator and leave **Also remove provisioned packages** checked.

## What it will not touch

Critical packages stay hidden and are blocked again right before removal. That includes the Microsoft Store, winget (`Microsoft.DesktopAppInstaller`), VCLibs, UI XAML, .NET Native, Windows App Runtime, Windows Security, the shell, Start menu, Settings, sign-in components, WebView2, and media codecs.

Framework packages, packages marked non-removable, and system-signed packages that are not known removable apps are hidden too.

## Categories

- **Recommended Bloat**: common extras such as Clipchamp, News, Weather, Solitaire, Cortana, Teams, Copilot, and similar apps. **Select Recommended** checks only this group.
- **Microsoft Apps**: useful apps such as Calculator, Photos, Paint, Notepad, Snipping Tool, the Xbox app, and Game Bar. These are never selected automatically.
- **Other Store Apps**: other removable Store or OEM apps, such as Spotify or a manufacturer companion app.

## View mode

The **Show** toggle in the filter bar defaults to **Installed Only**, which lists apps that are actually present for removal:

- **Installed**: registered for the current user. This is what Windows Settings > Apps shows for your account.
- **Other Users**: not registered for the current user, but still registered for another account. This status appears only when the script is running as Administrator.
- **Provisioned Only**: not registered for the current user, but still provisioned for new accounts. This status also requires Administrator.

Staged leftovers stay out of the installed list. After an app is uninstalled, Windows can keep a staged copy on disk, and `Get-AppxPackage -AllUsers` still returns that copy. The scan ignores those leftovers, so a catalog app you already removed stays **Removed**.

Switch to **All Microsoft Apps** to also list cataloged Recommended Bloat and Microsoft Apps that are no longer installed. Those rows show **Removed**, are dimmed, and cannot be selected for uninstall. Search and the category tabs work in both views. Seeing **Provisioned Only** or **Other Users** requires Administrator, because those scans need elevation.

Uninstall uses the live package registration for the selected scope. Current-user removal only removes packages registered for your account. **Remove for all users** removes registrations for every account. A staged leftover after a successful uninstall is not reported as still installed.

## Notes

Removal cannot be undone from this tool. Apps can be reinstalled later from the Microsoft Store.

The window needs an STA thread. Windows PowerShell uses STA by default. If a session is MTA and the script was started from a file, it relaunches itself in STA, including when the script path contains spaces. If it was piped in, it prints a short message instead.
