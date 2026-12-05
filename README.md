<p align="center">
  <img src="docs/logo.png" width="96" alt="BootLens logo">
</p>

<h1 align="center">BootLens · مِنظار</h1>

<p align="center">
  <b>See everything that starts with Windows, know what is safe to turn off, and undo any change in one click.</b><br>
  <b>كل ما يعمل مع ويندوز في شاشة واحدة، مع ما يمكن إيقافه بأمان، وإرجاع أي تغيير بضغطة.</b>
</p>

<p align="center">
  <img alt="Windows 10/11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4">
  <img alt="PowerShell 5.1" src="https://img.shields.io/badge/PowerShell-5.1-5391FE">
  <img alt="No install" src="https://img.shields.io/badge/install-none-2EA44F">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-blue">
</p>

<p align="center"><a href="#english">English</a> · <a href="#arabic">العربية</a></p>

<p align="center">
  <img src="docs/screenshots/main-en-dark.png" alt="BootLens main window (dark theme, demo data)" width="900">
</p>

---

<a id="english"></a>

## What is BootLens?

BootLens is a free, open-source Windows app that puts **services, startup programs and scheduled tasks** in one place.
It explains each one in plain language, sorts them by how important they are, and lets you turn off what you don't need **safely**. Every change is recorded and can be undone.

It is a single PowerShell file with a modern WPF interface. There is nothing to install, it never connects to the internet, and it collects no data.

## Features

- **One list for everything:** services, startup programs (registry *Run* keys and *Startup* folders, for all users and for you) and scheduled tasks (third-party ones plus Windows telemetry tasks).
- **Five clear categories**, each with a reason in Arabic and English:
  🔴 Suspicious · 🟠 Safe to disable · 🟡 Depends on usage · 🟢 Important · ⚪ No impact
- **Real program icons:** each item shows its program's own icon (Ubisoft, Steam, NVIDIA…), read locally from its file. Windows components show the Windows logo, so you can tell them apart at a glance.
- **Suspicious item detection:** programs that run from Temp, Downloads, the Recycle Bin or a network location, hidden or encoded PowerShell commands, and unsigned files in AppData.
- **Recently added view:** new or changed startup entries since the last scan, which is a common sign of unwanted software.
- **Disabled by me view:** everything you turned off, with the date. Restore one item or many exactly as they were, for example *Automatic (Delayed)*.
- **Safe by design:**
  - Important Windows items are locked unless you turn on *Expert mode*.
  - Startup programs are disabled the same way Task Manager does it, so nothing is deleted.
  - A *Create restore point* button and *Undo all changes* are always there.
- **Details for each item:** publisher, digital signature, memory use, command line and location. One click opens the file location, the matching Windows tool (Services, Task Scheduler, or the exact Registry key), a Google search, or a **VirusTotal hash lookup**. Only the SHA-256 hash is sent; the file itself is never uploaded.
- **Boot speed card:** last boot time, the average of the last 5 boots, the trend, and uptime.
- **Reports:** HTML report and CSV (Excel) export. **Personal info is removed automatically:** user name, PC name, profile path, SIDs and emails. CSV cells are also protected against formula injection.
- **Looks and feel:**
  - Light, Dark, Midnight or System theme, and 8 accent colours.
  - Text size from 80% to 160%.
  - Arabic and English. The layout always stays left-to-right, and only the text direction changes.
- **Limited mode:** without administrator rights you can still view everything and manage your own startup programs.
- **Custom rules:** add your own classifications in `rules-custom.txt` (see `rules-custom.example.txt`).

## Screenshots

> All screenshots use the built-in **demo data** (`-Demo`), not a real PC.

| Arabic · Light | Disabled by me · Midnight |
|---|---|
| ![Arabic light](docs/screenshots/main-ar-light.png) | ![Disabled by me](docs/screenshots/mine-ar-midnight.png) |
| **Recently added · Light + Teal** | **Settings** |
| ![Recently added](docs/screenshots/new-en-light.png) | ![Settings](docs/screenshots/settings-ar.png) |

<p align="center"><img src="docs/screenshots/about-en.png" alt="About" width="360"></p>

## Download and run

1. Download the latest **BootLens.zip** from the [Releases](../../releases) page, or click **Code → Download ZIP**.
2. Right-click the zip → **Properties** → tick **Unblock** → **OK**. Then extract it.
3. Double-click **`BootLens.bat`** and accept the administrator prompt.

> **Requirements:** Windows 10 or 11 with Windows PowerShell 5.1, which is built in. Nothing else is needed.

**Quick start**

1. Click **Create restore point** for an extra backup.
2. Click the **Safe to disable** card and review the list.
3. Click **Select recommended**, then **Apply to selected**.
4. Restart your PC. Changed your mind? Use **Disabled by me → Restore original**, or **Undo all changes**.

**Keyboard shortcuts:**

| Shortcut | Action |
|---|---|
| `F5` | Rescan |
| `Ctrl+F` | Search |
| `Enter` in the search box | Search Google |
| `Esc` | Clear the search |
| `Space` | Tick or untick the selected row |
| `Ctrl` + `+` / `-` / `0`, or `Ctrl` + mouse wheel | Text size |

**Command-line options** (run with `powershell -ExecutionPolicy Bypass -File BootLens.ps1 …`):

| Option | What it does |
|---|---|
| `-Demo` | Sample data. Nothing on your PC is read or changed. Good for trying it out. |
| `-NoElevate` | Don't ask for administrator rights (limited mode). |
| `-ScanOnly` | Print a text summary in the console, with no window. |
| `-Lang ar\|en`, `-Theme light\|dark\|midnight`, `-Accent <name>`, `-Scale 0.8-1.6`, `-Tab all\|mine\|new` | Start with these settings. |

## Privacy and safety

- **No internet connection and no telemetry.** The app only opens your browser when you click *Google* or *VirusTotal*.
- All data stays on your PC in `%LOCALAPPDATA%\BootLens\`:
  - `settings.json`
  - `changes.json` (the undo log)
  - `disabled-by-me.json`
  - `seen.json` (used for *Recently added*)
- Reports are saved to your **Documents** folder with personal details removed, so you can share them.
- Commands are run with full paths (for example `%SystemRoot%\System32\…`), so a file with the same name placed next to the app is never used.
- Network paths (`\\server\…`) and network drives are never opened, so your PC never sends its Windows sign-in to an outside server.
- The code is a single readable file, so you can review it before running it.

## Custom rules

Copy `rules-custom.example.txt` to `rules-custom.txt` next to `BootLens.ps1` and add lines like:

```text
svc: Spooler >> disable >> لا أملك طابعة. >> I don't have a printer.
pat: Discord >> optional >> أحتاج إشعارات ديسكورد. >> I need Discord notifications.
```

Categories: `suspicious`, `disable`, `optional`, `critical`, `neutral`. Your rules take priority over the built-in ones, but they can never downgrade an *Important* item.

## Contributing

Bug reports, rule suggestions and translations are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). To report a security problem privately, see [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © 2026 **oPrelance**

---

<a id="arabic"></a>

<div dir="rtl">

## ما هو مِنظار؟

**مِنظار (BootLens)** برنامج مجاني ومفتوح المصدر لويندوز، يجمع **الخدمات وبرامج بدء التشغيل والمهام المجدولة** في شاشة واحدة.
يشرح كل عنصر بلغة بسيطة، ويرتّبها حسب أهميتها، ويتيح لك إيقاف ما لا تحتاجه **بأمان**. كل تغيير يُسجَّل ويمكن التراجع عنه.

البرنامج ملف PowerShell واحد بواجهة حديثة، ولا يحتاج إلى تثبيت. لا يتصل بالإنترنت ولا يجمع أي بيانات.

## المميزات

- **قائمة واحدة لكل شيء:** الخدمات، وبرامج بدء التشغيل (مفاتيح Run في السجل ومجلدات Startup، لكل المستخدمين ولك)، والمهام المجدولة (لبرامج الطرف الثالث، ومهام جمع البيانات في ويندوز).
- **5 تصنيفات واضحة** مع سبب لكل عنصر:
  🔴 مشبوه — افحصه · 🟠 يُنصح بإيقافه · 🟡 حسب استخدامك · 🟢 مهم — لا توقفه · ⚪ لا يؤثر — اتركه
- **أيقونات البرامج الحقيقية:** كل عنصر يظهر بأيقونة برنامجه (يوبي سوفت، ستيم، إنفيديا…)، وتُقرأ من ملفه داخل جهازك. وعناصر ويندوز تظهر بشعار ويندوز، فتميّزها من أول نظرة.
- **كشف العناصر المشبوهة:** برامج تعمل من مجلد Temp أو التنزيلات أو سلة المحذوفات أو من مسار على الشبكة، وأوامر PowerShell مخفية أو مشفّرة، وملفات غير موقّعة في AppData.
- **قائمة «الجديد مؤخراً»:** العناصر التي أُضيفت أو تغيّرت منذ آخر فحص، وهذه علامة شائعة على برامج غير مرغوبة.
- **قائمة «ما عطّلته أنا»:** كل ما أوقفته مع تاريخه. أرجِع عنصراً واحداً أو عدة عناصر كما كانت بالضبط.
- **الأمان أولاً:**
  - العناصر المهمة محمية إلا بعد تفعيل «وضع الخبير».
  - برامج بدء التشغيل تُعطَّل بنفس طريقة «مدير المهام»، فلا يُحذف شيء.
  - زر «إنشاء نقطة استعادة» وزر «التراجع عن كل التغييرات» متاحان دائماً.
- **تفاصيل كل عنصر:** الناشر، والتوقيع الرقمي، واستهلاك الذاكرة، والأمر، والمكان. وبضغطة واحدة:
  - فتح مكان الملف.
  - فتح أداة ويندوز المناسبة: الخدمات، أو جدولة المهام، أو مفتاح السجل نفسه.
  - البحث في Google.
  - الفحص في **VirusTotal** ببصمة SHA-256 فقط، ولا يُرفع الملف نفسه.
- **بطاقة سرعة الإقلاع:** زمن آخر إقلاع، ومتوسط آخر 5 مرات، والاتجاه، ومدة التشغيل.
- **التقارير:** تقرير HTML وجدول CSV لبرنامج Excel. **تُحذف منهما معلوماتك الشخصية تلقائياً:** اسم المستخدم، واسم الجهاز، ومجلد المستخدم، والمعرّفات، والإيميلات.
- **المظهر:**
  - فاتح، أو داكن، أو ليلي، أو حسب ويندوز، مع 8 ألوان.
  - حجم الخط من 80% إلى 160%.
  - عربي وإنجليزي، وترتيب النافذة ثابت في اللغتين.
- **وضع محدود:** بدون صلاحيات المسؤول يمكنك عرض كل شيء وإدارة برامج بدء التشغيل الخاصة بك.

## التحميل والتشغيل

1. حمّل أحدث **BootLens.zip** من صفحة [Releases](../../releases)، أو من **Code → Download ZIP**.
2. اضغط بالزر الأيمن على الملف المضغوط ← **خصائص** ← فعّل **Unblock (إلغاء الحظر)** ← **موافق**، ثم فك الضغط.
3. انقر مرتين على **`BootLens.bat`** ووافق على طلب صلاحيات المسؤول.

> **المتطلبات:** ويندوز 10 أو 11، وفيهما PowerShell 5.1 من الأساس. لا تحتاج أي شيء آخر.

**الاستخدام السريع**

1. اضغط «إنشاء نقطة استعادة» كاحتياط إضافي.
2. اضغط بطاقة «يُنصح بإيقافه» وراجع القائمة.
3. اضغط «تحديد المُوصى بإيقافه» ثم «تطبيق على المحدد».
4. أعد تشغيل الجهاز. إذا ندمت، استخدم «ما عطّلته أنا ← أرجعه كما كان» أو «التراجع عن كل التغييرات».

**تجربة بدون أي تغيير على جهازك:** شغّل البرنامج مع الخيار `-Demo` لعرض بيانات تجريبية.

## الخصوصية والأمان

- **لا اتصال بالإنترنت ولا جمع بيانات.** يُفتح المتصفح فقط عندما تضغط Google أو VirusTotal.
- كل البيانات تبقى في جهازك في المجلد `%LOCALAPPDATA%\BootLens\`.
- التقارير تُحفظ في مجلد **المستندات** بدون معلوماتك الشخصية، فيمكنك مشاركتها بأمان.
- لا يفتح البرنامج أي مسار على الشبكة، فلا يرسل جهازك بيانات تسجيل دخولك لأي خادم خارجي.
- الكود ملف واحد مقروء، فيمكنك مراجعته قبل التشغيل.

## الترخيص

[MIT](LICENSE) © 2026 **oPrelance**

</div>
