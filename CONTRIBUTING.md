# Contributing · المساهمة

Thanks for helping make BootLens better!

## Ways to help

- **Report a bug.** Open an issue with your Windows version, the BootLens version and the steps to reproduce. A screenshot helps.
  Please remove personal details first. You can also use **HTML report** in the app, which hides them automatically.
- **Suggest a rule.** If a service, startup program or task is classified wrongly or has no explanation, open an issue with its name, the publisher, and what you think the category should be.
- **Improve translations.** All texts are in the `$script:StrAr` and `$script:StrEn` tables near the top of `BootLens.ps1`. Both tables must keep the same keys.

## Making changes

1. The whole app is one file, `BootLens.ps1`. It needs Windows PowerShell 5.1 and WPF, and has no other dependencies.
2. Try your change with demo data first, which changes nothing on your PC:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\BootLens.ps1 -Demo
   ```

3. Check the script still parses:

   ```powershell
   $e = $null; [void][Management.Automation.Language.Parser]::ParseFile((Resolve-Path .\BootLens.ps1), [ref]$null, [ref]$e); $e
   ```

4. Keep the layout left-to-right in both languages. Only text direction changes for Arabic.
5. Never add network calls, telemetry or code that runs text from the scan.

Built-in rules use this format (one line each):

```text
svc: ServiceName1, ServiceName2 >> category >> السبب بالعربي >> English reason
task: \Full\Task\Path >> category >> ... >> ...
pat: regex >> category >> ... >> ...
```

Categories: `suspicious`, `disable`, `optional`, `critical`, `neutral`.

<div dir="rtl">

## بالعربي باختصار

- للإبلاغ عن مشكلة: افتح Issue واذكر إصدار ويندوز والبرنامج وخطوات تكرارها، واحذف معلوماتك الشخصية من الصور.
- لاقتراح تصنيف لخدمة أو برنامج: اذكر اسمه والناشر والتصنيف المقترح.
- جرّب أي تعديل أولاً بالخيار `-Demo` حتى لا يتغيّر شيء في جهازك.

</div>
