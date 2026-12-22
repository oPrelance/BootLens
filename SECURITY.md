# Security policy · سياسة الأمان

## Reporting a vulnerability

Please **do not open a public issue** for security problems.

Use GitHub's private reporting: open the **Security** tab of this repository → **Report a vulnerability**.
Please include the Windows version, the BootLens version (shown in *About*), and the steps to reproduce.

You will get a reply as soon as possible. Once a fix is released, you will be credited in the changelog if you wish.

## The app's security design

- No network connections, no telemetry, and no auto-update. A browser opens only when the user clicks a link button (*Google*, *VirusTotal*, *GitHub page*, *Check for updates*), and it never inherits administrator rights. Only a SHA-256 hash is sent to VirusTotal, never the file.
- External programs are started by full path (`%SystemRoot%\System32\…`, `$PSHOME`), so a planted file next to the app is never used.
- Only files on local drives are read (for version info, signatures and icons). Network paths (`\\server\…`) and network drives are never opened, so a malicious entry can't make the PC send its Windows sign-in (NTLM) to an outside server.
- File paths are checked before they are opened, and text from the scan is never run as code.
- Important Windows items cannot be changed unless *Expert mode* is on. Custom rules cannot unprotect them.
- Every change is logged in `%LOCALAPPDATA%\BootLens\changes.json` and can be undone. The log is saved in two steps with a backup copy, and only one copy of the app can run at a time, so it can't be lost or mixed up.
- Optional monitoring is a scheduled task that runs with normal rights, never as administrator, because its script lives in the user's own data folder. It only reads. Its notification button opens the app through a `bootlens:` link; any text in such a link is ignored.
- Exported reports remove the user name, PC name, profile path, SIDs and email addresses. CSV cells are guarded against formula injection.

## الإبلاغ عن ثغرة

<div dir="rtl">

من فضلك **لا تفتح Issue عاماً** لمشاكل الأمان.
استخدم البلاغ الخاص في GitHub: تبويب **Security** في المستودع ← **Report a vulnerability**، واذكر إصدار ويندوز وإصدار البرنامج وخطوات تكرار المشكلة.

</div>
