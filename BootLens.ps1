#requires -Version 5.1
<#
    مِنظار — BootLens
    يجمع الخدمات وبرامج بدء التشغيل والمهام المجدولة، ويصنّفها، ويتيح تعطيلها وإرجاعها بأمان.
    Collects services, startup programs and scheduled tasks, classifies them and lets you disable / restore them safely.

    Author : oPrelance
    License: MIT (see LICENSE)

    خيارات / Options:
      -NoElevate            بدون طلب صلاحيات المسؤول / don't ask for admin rights
      -ScanOnly             فحص نصي بدون واجهة / text-only scan
      -Demo                 بيانات تجريبية ولا يغيّر شيئاً في الجهاز / sample data, changes nothing on the PC
      -Snapshot <png>       (اختبار) حفظ صورة للواجهة ثم الإغلاق / (testing) save a UI screenshot and exit
      -Lang ar|en  -Theme light|dark|midnight  -Accent <name>  -Scale <0.8-1.6>  -Tab all|mine|new  -Dialog settings|about|boot
#>
param(
    [switch]$NoElevate,
    [switch]$ScanOnly,
    [switch]$Demo,
    [string]$Snapshot,
    [string]$Lang,
    [string]$Theme,
    [string]$Accent,
    [double]$Scale,
    [ValidateSet('', 'all', 'mine', 'new')][string]$Tab = '',
    [ValidateSet('', 'settings', 'about', 'boot')][string]$Dialog = ''
)

$ErrorActionPreference = 'Continue'
Set-StrictMode -Off

# ---- معلومات البرنامج / App info ----
$script:Version = '1.1'
$script:Author  = 'oPrelance'
# ضع رابط مستودعك على GitHub هنا بعد إنشائه (اتركه فارغاً لإخفاء الزر)
# Put your GitHub repository URL here once it exists (leave empty to hide the button)
$script:RepoUrl = 'https://github.com/oPrelance/BootLens'

$script:IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$script:AppDir  = Split-Path -Parent $PSCommandPath
$script:Demo    = [bool]$Demo
# مسار كامل لـ PowerShell حتى لا يُشغَّل ملف مزيّف بنفس الاسم من مجلد البرنامج
# Full path to PowerShell so a planted powershell.exe next to the app is never used
$script:PsExe   = Join-Path $PSHOME 'powershell.exe'

if ($script:Demo) {
    $script:DataDir = Join-Path ([IO.Path]::GetTempPath()) 'BootLens-demo'
    if (Test-Path -LiteralPath $script:DataDir) { Remove-Item -LiteralPath $script:DataDir -Recurse -Force -ErrorAction SilentlyContinue }
} elseif ($env:BOOTLENS_DATA_DIR) {
    $script:DataDir = $env:BOOTLENS_DATA_DIR
} else {
    $script:DataDir = Join-Path $env:LOCALAPPDATA 'BootLens'
    # نقل بيانات النسخة السابقة (حارس الإقلاع) تلقائياً / migrate data from the previous name (Startup Guardian)
    $old = Join-Path $env:LOCALAPPDATA 'StartupGuardian'
    if (-not $Snapshot -and -not (Test-Path -LiteralPath $script:DataDir) -and (Test-Path -LiteralPath $old)) {
        try { Copy-Item -LiteralPath $old -Destination $script:DataDir -Recurse -ErrorAction Stop } catch { }
    }
}
$script:ChangeLog    = Join-Path $script:DataDir 'changes.json'
$script:MineFile     = Join-Path $script:DataDir 'disabled-by-me.json'
$script:SettingsFile = Join-Path $script:DataDir 'settings.json'
$script:SeenFile     = Join-Path $script:DataDir 'seen.json'
$script:BootsFile    = Join-Path $script:DataDir 'boots.json'
$script:ImpactFile   = Join-Path $script:DataDir 'impact.json'
# التقارير تُحفظ في «المستندات» / reports are saved to Documents
$script:ExportDir    = [Environment]::GetFolderPath('MyDocuments')
if (-not $Snapshot) { New-Item -ItemType Directory -Force -Path $script:DataDir | Out-Null }

# خيارات التشغيل تنتقل للنسخة التي تعمل كمسؤول (قيم معروفة فقط) / start options are passed on to the elevated copy (known values only)
function Get-ForwardArgs {
    $a = @()
    if ($Lang -in 'ar', 'en') { $a += '-Lang', $Lang }
    if ($Theme -in 'light', 'dark', 'midnight', 'system') { $a += '-Theme', $Theme }
    if ($Accent -match '^[a-z]{3,10}$') { $a += '-Accent', $Accent }
    if ($Scale -gt 0) { $a += '-Scale', $Scale.ToString([Globalization.CultureInfo]::InvariantCulture) }
    if ($Tab) { $a += '-Tab', $Tab }
    if ($Dialog) { $a += '-Dialog', $Dialog }
    return $a
}

if (-not $script:IsAdmin -and -not $NoElevate -and -not $ScanOnly -and -not $Snapshot -and -not $script:Demo) {
    try {
        Start-Process -FilePath $script:PsExe -Verb RunAs -ErrorAction Stop -ArgumentList (
            @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"{0}"' -f $PSCommandPath)) + @(Get-ForwardArgs))
        exit
    } catch { }
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.ServiceProcess, System.Drawing

if (-not ('BlItem' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
public class BlItem : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler PropertyChanged;
    private void OnChanged(string p) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(p)); }
    private bool _selected; private string _status; private string _startMode; private bool _active; private bool _isMine; private string _disabledOn;
    private string _rawStatus; private string _rawStartMode;
    public bool Selected { get { return _selected; } set { _selected = value; OnChanged("Selected"); } }
    public string Status { get { return _status; } set { _status = value; OnChanged("Status"); } }
    public string StartMode { get { return _startMode; } set { _startMode = value; OnChanged("StartMode"); } }
    public bool Active { get { return _active; } set { _active = value; OnChanged("Active"); } }
    public bool IsMine { get { return _isMine; } set { _isMine = value; OnChanged("IsMine"); } }
    public string DisabledOn { get { return _disabledOn; } set { _disabledOn = value; OnChanged("DisabledOn"); } }
    public string RawStatus { get { return _rawStatus; } set { _rawStatus = value; OnChanged("RawStatus"); } }
    public string RawStartMode { get { return _rawStartMode; } set { _rawStartMode = value; OnChanged("RawStartMode"); } }
    // per-user services get a random suffix each logon (CDPUserSvc_3f1a2): ignore it so the key stays stable
    public static string MakeKey(string kind, string name) {
        string n = name ?? "";
        if (kind == "service") n = Regex.Replace(n, "_[0-9a-fA-F]{4,}$", "");
        return kind + "|" + n;
    }
    public string Key { get { return MakeKey(Kind, Name); } }
    public string Kind { get; set; }
    public string KindText { get; set; }
    public string Name { get; set; }
    public string DisplayName { get; set; }
    public string Description { get; set; }
    public string Path { get; set; }
    public string CommandLine { get; set; }
    public string Publisher { get; set; }
    public string Signature { get; set; }
    public string Location { get; set; }
    public string CatKey { get; set; }
    public string CatText { get; set; }
    public string Reason { get; set; }
    public int SortOrder { get; set; }
    public double MemoryMB { get; set; }
    public string MemoryText { get; set; }
    public bool IsWindows { get; set; }
    public string ApprovedKey { get; set; }
    public string ValueName { get; set; }
    public string TaskPath { get; set; }
    public string TaskName { get; set; }
    public bool IsNew { get; set; }
    public bool IsChanged { get; set; }
    public string NewSince { get; set; }
    public string NewNote { get; set; }
    // the program's own icon (an ImageSource), read locally from its file
    private object _icon;
    public object Icon { get { return _icon; } set { _icon = value; OnChanged("Icon"); OnChanged("HasIcon"); } }
    // what the program cost during the last measured boot
    public string ImpactKey { get; set; }
    public string ImpactText { get; set; }
    public string ImpactDetail { get; set; }
    public double ImpactScore { get; set; }
    public double ImpactSort { get { return System.Math.Round(ImpactScore, 2) * 1000000 + MemoryMB; } }
    public double ImpactBar { get; set; }
    // estimated seconds this program adds to the boot (-1 = not measured)
    public double Delay = -1;
    public string DelayText { get; set; }
    public string ImpactTip { get; set; }
    public bool HasIcon { get { return _icon != null; } }
}
public static class BlNative
{
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)]
    private static extern int SHLoadIndirectString(string source, System.Text.StringBuilder buffer, int size, IntPtr reserved);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr hwnd, System.Text.StringBuilder name, int size);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hwnd, int cmd);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hwnd);
    // resolves a Store app's "ms-resource:" name to readable text
    public static string LoadText(string source)
    {
        try { System.Text.StringBuilder b = new System.Text.StringBuilder(512); return SHLoadIndirectString(source, b, b.Capacity, IntPtr.Zero) == 0 ? b.ToString() : ""; } catch { return ""; }
    }
    public static bool Activate(string title)
    {
        // only our own kind of window: a folder called "BootLens" open in Explorer has the same title
        IntPtr h = IntPtr.Zero;
        while ((h = FindWindowEx(IntPtr.Zero, h, null, title)) != IntPtr.Zero)
        {
            System.Text.StringBuilder c = new System.Text.StringBuilder(256); GetClassName(h, c, c.Capacity);
            if (!c.ToString().StartsWith("HwndWrapper[")) continue;
            if (IsIconic(h)) ShowWindow(h, 9);
            SetForegroundWindow(h); return true;
        }
        return false;
    }
    public static void SetDarkTitleBar(IntPtr hwnd, bool dark)
    {
        int v = dark ? 1 : 0;
        try { if (DwmSetWindowAttribute(hwnd, 20, ref v, 4) != 0) DwmSetWindowAttribute(hwnd, 19, ref v, 4); } catch { }
    }
    // Windows 11: title bar colour (ignored on Windows 10)
    public static void SetCaptionColors(IntPtr hwnd, int caption, int text)
    {
        try { DwmSetWindowAttribute(hwnd, 35, ref caption, 4); DwmSetWindowAttribute(hwnd, 36, ref text, 4); } catch { }
    }
    public static void SetAppId(string id) { try { SetCurrentProcessExplicitAppUserModelID(id); } catch { } }
}
'@
}

# ======================================================================
#  ملفات البيانات / Data files
#  الكتابة على مرحلتين مع نسخة احتياطية: انقطاع الكهرباء أثناء الحفظ لا يُضيع سجل التراجع
#  Written in two steps with a backup: a crash while saving never loses the undo log
# ======================================================================
function Read-JsonFile([string]$Path) {
    foreach ($p in $Path, "$Path.bak") {
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { continue }
        try { $j = ConvertFrom-Json ([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)); if ($j -is [array] -or $null -ne $j) { return , $j } } catch { }
    }
    return $null
}
function Write-JsonFile([string]$Path, $Obj, [switch]$Compress) {
    $tmp = "$Path.tmp"
    [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $Obj -Depth 4 -Compress:$Compress), (New-Object System.Text.UTF8Encoding($true)))
    if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($tmp, $Path, "$Path.bak") } else { [IO.File]::Move($tmp, $Path) }
}
function Remove-JsonFile([string]$Path) { foreach ($p in $Path, "$Path.bak") { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } } }

# ======================================================================
#  الإعدادات / Settings
# ======================================================================
$script:Accents = [ordered]@{
    blue = '#2563EB'; indigo = '#4F46E5'; violet = '#7C3AED'; pink = '#BE185D'
    orange = '#C2410C'; green = '#047857'; teal = '#0F766E'; slate = '#475569'
}
function Read-Settings {
    $s = [pscustomobject]@{ Language = 'ar'; Theme = 'system'; Accent = 'blue'; ShowWin = $false; ConfirmEach = $false; Scale = 1.0; MonAsked = $false }
    $j = Read-JsonFile $script:SettingsFile
    if ($j) { foreach ($p in 'Language', 'Theme', 'Accent', 'ShowWin', 'ConfirmEach', 'Scale', 'MonAsked') { if ($null -ne $j.$p) { $s.$p = $j.$p } } }
    # قيم غير صالحة في الملف لا توقف البرنامج / invalid values in the file never crash the app
    if ("$($s.Language)" -notin 'ar', 'en') { $s.Language = 'ar' }
    if ("$($s.Theme)" -notin 'light', 'dark', 'midnight', 'system') { $s.Theme = 'system' }
    if (-not $script:Accents.Contains("$($s.Accent)")) { $s.Accent = 'blue' }
    $s.ShowWin = [bool]$s.ShowWin; $s.ConfirmEach = [bool]$s.ConfirmEach; $s.MonAsked = [bool]$s.MonAsked
    $sc = 1.0; if (-not [double]::TryParse("$($s.Scale)", [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$sc)) { $sc = 1.0 }
    $s.Scale = [Math]::Min(1.6, [Math]::Max(0.8, $sc))
    return $s
}
function Save-Settings { if (-not $Snapshot -and -not $script:Demo) { try { Write-JsonFile $script:SettingsFile $script:Settings } catch { } } }

$script:Settings = Read-Settings
if ($Lang -in 'ar', 'en') { $script:Settings.Language = $Lang }
if ($Theme -in 'light', 'dark', 'midnight', 'system') { $script:Settings.Theme = $Theme }
if ($Accent -and $script:Accents.Contains($Accent)) { $script:Settings.Accent = $Accent }
if ($Scale) { $script:Settings.Scale = [Math]::Min(1.6, [Math]::Max(0.8, $Scale)) }

# ======================================================================
#  النصوص / Strings
# ======================================================================
$script:StrAr = @{
    app_title = 'BootLens'; win_title = 'BootLens'
    rescan = 'إعادة الفحص'; settings = 'الإعدادات'; about = 'حول البرنامج'
    nav_views = 'العرض'; nav_tools = 'أدوات'; nav_boot = 'سرعة الإقلاع'
    view_all = 'كل العناصر'; view_mine = 'ما عطّلته أنا'; view_new = 'الجديد مؤخراً'
    page_all_sub = 'كل الخدمات وبرامج بدء التشغيل والمهام المجدولة، مصنّفة حسب أهميتها — وكل تغيير قابل للإرجاع.'
    page_mine_sub = 'كل ما عطّلته من البرنامج في مكان واحد — أرجع أي عنصر كما كان بضغطة.'
    page_new_sub = 'ما أضاف نفسه للإقلاع أو تغيّر خلال آخر {0} يوماً. البرامج الضارة تضيف نفسها هنا، فراجعه.'
    banner = 'صلاحيات محدودة: يمكنك تغيير برامج بدء التشغيل الخاصة بك فقط. الخدمات والمهام تحتاج تشغيله كمسؤول.'
    banner_user = 'البرنامج يعمل بحساب مسؤول مختلف عن حسابك الحالي، لذلك قد لا تظهر برامج بدء التشغيل الخاصة بحسابك.'
    demo_banner = 'وضع العرض التجريبي: البيانات وهمية للتوضيح، ولن يتغيّر أي شيء في جهازك.'
    run_admin = 'تشغيل كمسؤول'
    card_susp = 'مشبوه — افحصه'; card_disable = 'يُنصح بإيقافه'; card_optional = 'حسب استخدامك'; card_critical = 'مهم — لا توقفه'; card_neutral = 'لا يؤثر — اتركه'
    filters = 'تصفية'; filters_tip = 'فلاتر إضافية ووضع الخبير'
    card_sub = '{0} نشط'
    search_ph = 'ابحث بالاسم أو الناشر أو المسار…'; search_tip = 'Enter: ابحث في Google  •  Esc: مسح  •  Ctrl+F: الانتقال للبحث'
    kind_all = 'الكل'; kind_svc = 'الخدمات'; kind_startup = 'بدء التشغيل'; kind_task = 'المهام'
    active_only = 'النشط فقط'; show_win = 'خدمات ويندوز المحايدة'; expert = 'وضع الخبير'
    expert_tip = 'يسمح بتعطيل العناصر المصنّفة (مهم). لا تفعّله إلا إذا كنت تعرف ما تفعل.'
    sel_rec = 'تحديد المُوصى بإيقافه'; sel_all = 'تحديد الكل'; clear_sel = 'إلغاء التحديد'
    apply = 'تطبيق على المحدد'; apply_mine = 'إرجاع المحدد كما كان'
    restore_point = 'إنشاء نقطة استعادة'; undo_all = 'التراجع عن كل التغييرات'; report = 'تقرير HTML'; csv = 'تصدير جدول Excel'
    col_cat = 'التصنيف'; col_kind = 'النوع'; col_name = 'الاسم'; col_status = 'الحالة'; col_start = 'التشغيل'; col_pub = 'الناشر'; col_mem = 'الذاكرة'; col_why = 'لماذا؟'; col_date = 'تاريخ التعطيل'; col_id = 'المعرّف'; col_path = 'المسار'; col_sig = 'التوقيع'
    details_hint = 'اختر عنصراً من الجدول لعرض تفاصيله والإجراءات المتاحة له.'
    lbl_cmd = 'الأمر:'; lbl_loc = 'المكان:'; lbl_sig = 'التوقيع:'; mine_badge = 'عطّلته أنت في {0}'; mine_tip = 'عطّلته أنت من البرنامج'
    new_badge = 'جديد'; changed_badge = 'تغيّر'; new_note = 'ظهر لأول مرة في {0}'; changed_note = 'تغيّر البرنامج الذي يشغّله في {0}'
    b_disable = 'تعطيل'; b_enable = 'تفعيل'; b_manual = 'يدوي'; b_manual_tip = 'تعمل الخدمة فقط عندما يحتاجها برنامج'
    b_auto = 'تلقائي'; b_stop = 'إيقاف الآن'; b_start = 'تشغيل الآن'; b_open = 'موقع الملف'; b_web = 'Google'; b_web_tip = 'Google: ابحث عنه في Google لمعرفة ما هو'; b_revert = 'أرجعه كما كان'
    b_vt = 'VirusTotal'; b_vt_tip = 'VirusTotal: يحسب بصمة الملف (SHA-256) ويفتح تقريرها في VirusTotal. الملف نفسه لا يُرفع.'
    b_win = 'فتح في ويندوز'; b_win_tip = 'فتح في ويندوز — مكانه الأصلي: الخدمات، أو محرر السجل، أو مجلد بدء التشغيل، أو جدول المهام.'
    ready = 'جاهز'; mode_admin = 'يعمل كمسؤول'; mode_limited = 'صلاحيات محدودة'; mode_demo = 'عرض تجريبي'
    cat_suspicious = 'مشبوه — افحصه'; cat_disable = 'يُنصح بإيقافه'; cat_optional = 'حسب استخدامك'; cat_critical = 'مهم — لا توقفه'; cat_neutral = 'لا يؤثر — اتركه'
    dly = '≈ {0} ث'; dly_tiny = 'أقل من 0.1 ث'; dly_tip = 'يؤخّر إقلاعك {0} (تأثير {1}). {2}. وسيط آخر {3} إقلاعات.'; dly_line = 'يؤخّر إقلاعك {0} من أصل {1} — {2}'
    dly_rest = 'برامجك تأخذ {0} من أصل {1}، والباقي عمل ويندوز نفسه (مثل التحديثات والحماية).'
    dly_save = 'إيقاف المُوصى بإيقافه قد يوفّر {0} من أصل {1}.'; sum_save = '{0} عنصر نشط يُنصح بإيقافه، وقد يوفّر ذلك {1} من كل إقلاع. اضغط «تحديد المُوصى بإيقافه» للبدء.'; sel_save = 'محدد {0} — التوفير المتوقع {1} من كل إقلاع'
    col_impact = 'يؤخّر الإقلاع'; imp_high = 'عالٍ'; imp_medium = 'متوسط'; imp_low = 'منخفض'; imp_detail = 'معالج {0} ث · قرص {1} ميجا'; imp_line = 'تأثيره على الإقلاع: {0} — {1} (إقلاع {2})'
    r_own = 'مهمة مِنظار نفسه: تقيس الإقلاع وتنبّهك. تُوقفها من الإعدادات.'
    mon_enable = 'تفعيل المتابعة'; mon_later = 'ليس الآن (تجدها في الإعدادات)'; mon_later_s = 'يمكنك تفعيل المتابعة لاحقاً من الإعدادات.'; mon_task = 'BootLens: يقيس الإقلاع وينبّهك عند إضافة برنامج للإقلاع.'
    mon_pitch = 'فعّل المتابعة ليقيس مِنظار كل إقلاع، ويعرف أي برنامج يبطّئه، وينبّهك إذا أضاف برنامج نفسه للإقلاع.'
    mon_on = 'المتابعة تعمل. القياس يبدأ من الإقلاع القادم.'; mon_off = 'توقفت المتابعة وحُذفت مهمتها.'; mon_fail = 'تعذّر تغيير المتابعة:'; mon_other = 'البرنامج يعمل بحساب مسؤول مختلف عن حسابك، والمتابعة يجب أن تُفعّل من حسابك أنت.'
    set_mon = 'المتابعة التلقائية: قياس الإقلاع والتنبيهات'; set_mon_d = 'تعمل ثوانيَ بعد الدخول ثم كل 30 دقيقة وتنتهي، بصلاحيات عادية وبدون إنترنت. لا يبقى شيء يعمل في الخلفية.'
    boot_na_off = 'ويندوز لم يقس إقلاعك مؤخراً. فعّل المتابعة ليقيسه مِنظار.'; boot_na_wait = 'القياس يبدأ من الإقلاع القادم.'; boot_open = 'تقرير الإقلاع'
    cmp_card_faster = '▼ أسرع بـ {0} منذ تغييراتك'; cmp_card_slower = '▲ أبطأ بـ {0} منذ تغييراتك'
    br_title = 'تقرير الإقلاع'; br_since = 'منذ أن عطّلت برامج من مِنظار'; br_before = 'قبل تغييراتك'; br_after = 'بعدها'; br_mark = 'تغييراتك'
    br_faster = 'أسرع بـ {0}'; br_slower = 'أبطأ بـ {0}'; br_same = 'لا فرق ملحوظ'; br_detail = 'من {0} إلى {1} ({2}%) — مقارنة {3} إقلاعات قبل التغييرات و{4} بعدها.'; br_early = 'النتيجة مبدئية، وتصبح أدق بعد عدة إقلاعات.'
    br_wait = 'أعد تشغيل جهازك'; br_wait_s = 'بعد الإقلاع القادم ستظهر هنا مقارنة قبل وبعد تغييراتك.'
    br_nobefore = 'لا يوجد قياس قبل تغييراتك، لذلك لا يمكن المقارنة. أي تعطيل جديد ستظهر نتيجته هنا.'; br_nochange = 'عندما تعطّل برامج، ستظهر هنا مقارنة سرعة الإقلاع قبل وبعد.'
    br_empty = 'لا توجد قياسات بعد'; br_empty_on = 'المتابعة تعمل، وأول قياس سيظهر بعد الإقلاع القادم.'; br_empty_off = 'فعّل المتابعة من الأسفل، ثم أعد تشغيل جهازك.'
    br_plot_own = 'الثواني من تسجيل الدخول حتى يصبح الجهاز جاهزاً'; br_plot_win = 'زمن الإقلاع بالثواني كما قاسه ويندوز'
    br_top = 'الأثقل على إقلاعك'; br_sort = 'عرضها في الجدول'; br_none_on = 'تظهر القائمة بعد الإقلاع القادم.'; br_none_off = 'فعّل المتابعة لمعرفة أي برنامج يبطّئ إقلاعك.'
    k_store = 'تطبيق متجر'; loc_store = 'متجر مايكروسوفت'; sig_store = 'من متجر مايكروسوفت ✔'
    m_policy = 'هذا العنصر تتحكم به سياسة من مدير النظام، ولا يمكن تغييره من هنا.'; m_svc_slow = 'الخدمة لم تستجب خلال الوقت المتوقع. أعد الفحص بعد قليل لمعرفة حالتها.'
    m_running = 'مِنظار يعمل بالفعل. ابحث عن نافذته في شريط المهام.'; yes = 'نعم'; no = 'لا'; ok = 'حسناً'
    sum_mem = '{0} عنصر نشط يُنصح بإيقافه، ويستهلك الآن {1} ميجابايت تقريباً من الذاكرة. اضغط «تحديد المُوصى بإيقافه» للبدء.'
    sum_some = '{0} عنصر نشط يُنصح بإيقافه. اضغط «تحديد المُوصى بإيقافه» للبدء.'; sum_clean = 'ممتاز! لا يوجد عنصر نشط يُنصح بإيقافه.'
    details_close = 'إغلاق التفاصيل (Esc)'; upd_check = 'البحث عن تحديث'; upd_tip = 'يفتح صفحة آخر إصدار في المتصفح. البرنامج نفسه لا يتصل بالإنترنت.'
    k_service = 'خدمة'; k_startup = 'بدء التشغيل'; k_task = 'مهمة مجدولة'
    sm_Auto = 'تلقائي'; sm_DelayedAuto = 'تلقائي (مؤجل)'; sm_Manual = 'يدوي'; sm_Disabled = 'معطّل'; sm_Boot = 'نظام (إقلاع)'; sm_System = 'نظام (إقلاع)'; sm_Unknown = 'غير معروف'
    st_Running = 'يعمل'; st_Stopped = 'متوقف'; st_Paused = 'متوقف مؤقتاً'; st_other = 'قيد التغيير'
    su_enabled = 'مفعّل مع الإقلاع'; su_disabled = 'معطّل'; su_running = 'يعمل الآن'; su_notrunning = 'غير مشغّل'
    t_running = 'تعمل الآن'; t_ready = 'جاهزة'; t_disabled = 'معطّلة'; t_enabled = 'مفعّلة'; t_notrigger = 'بدون مشغّل'; t_other = 'مشغّل آخر'; t_com = '(إجراء COM)'
    tr_logon = 'عند تسجيل الدخول'; tr_boot = 'عند الإقلاع'; tr_daily = 'يومياً'; tr_weekly = 'أسبوعياً'; tr_time = 'في وقت محدد'; tr_idle = 'عند خمول الجهاز'; tr_event = 'عند حدث'; tr_session = 'عند تغيير الجلسة'; tr_reg = 'عند التسجيل'
    sig_windows = 'مكوّن من نظام ويندوز'; unknown = 'غير معروف'; file_missing = 'الملف غير موجود'
    sig_ok = 'موقّع رقمياً ✔'; sig_none = 'غير موقّع ✖'; sig_bad = 'توقيع غير صالح ({0})'; sig_err = 'تعذّر فحص التوقيع'
    loc_services = 'خدمات ويندوز (services.msc)'; loc_hkcu = 'السجل — المستخدم الحالي (HKCU\...\Run)'; loc_hklm = 'السجل — كل المستخدمين (HKLM\...\Run)'; loc_wow = 'السجل — برامج 32-بت (HKLM\WOW6432Node\...\Run)'
    loc_fuser = 'مجلد بدء التشغيل — المستخدم الحالي'; loc_fall = 'مجلد بدء التشغيل — كل المستخدمين'; loc_task = 'جدول المهام: '
    scan_title = 'جارٍ الفحص…'
    scan_procs = 'جارٍ قراءة العمليات النشطة...'; scan_svcs = 'جارٍ فحص الخدمات... {0}/{1}'; scan_startup = 'جارٍ فحص برامج بدء التشغيل...'; scan_tasks = 'جارٍ فحص المهام المجدولة...'; scan_icons = 'جارٍ تحميل أيقونات البرامج...'
    scan_done = 'اكتمل الفحص: {0} خدمة، {1} برنامج بدء تشغيل، {2} مهمة مجدولة.'; scan_pending = ' — لديك {0} تغيير/تغييرات مسجّلة يمكن التراجع عنها'; scan_new = ' — {0} جديد مؤخراً'; scan_err = 'حدث خطأ أثناء الفحص:'
    showing = 'يُعرض {0} من {1}'; filter_cat = ' — التصنيف: {0} (اضغط البطاقة مرة أخرى للإلغاء)'
    empty_mine_t = 'لم تعطّل شيئاً بعد'; mine_empty = 'أي عنصر تعطّله من البرنامج سيظهر هنا مع تاريخه، لتجده وترجعه بسهولة.'
    empty_new_t = 'لا يوجد شيء جديد'; new_empty = 'مِنظار يتذكر ما رآه في كل فحص، وينبّهك هنا إذا أضاف أي برنامج نفسه للإقلاع أو للمهام المجدولة أو كخدمة.'
    new_first = 'هذا أول فحص، فحُفظت الحالة الحالية كمرجع. من الفحص القادم سيظهر هنا أي شيء جديد يضيف نفسه.'
    empty_search_t = 'لا توجد نتائج'; empty_search = 'جرّب كلمة أخرى، أو اضغط Enter للبحث عنها في Google.'
    r_temp = 'يعمل من مجلد مؤقت (Temp) — سلوك شائع لدى البرامج الضارة. افحصه بمضاد فيروسات.'
    r_odd = 'يعمل من مجلد غير معتاد للبرامج (المجلد العام/التنزيلات/سلة المحذوفات).'
    r_network = 'يعمل من مسار على الشبكة وليس من هذا الجهاز؛ هذا غير معتاد للبرامج. تأكد أنك تعرفه.'
    r_hidden = 'أمر تشغيل مخفي أو مشفّر عبر PowerShell/سكربت — أسلوب تستخدمه البرامج الضارة كثيراً. افحصه.'
    r_unsigned = 'ملف غير موقّع رقمياً وبلا اسم شركة يعمل من AppData. تأكد أنك تعرف مصدره.'
    r_missing = 'الملف الذي يشير إليه غير موجود — غالباً بقايا برنامج محذوف. تعطيله آمن.'
    r_win_auto = 'خدمة من ويندوز تعمل تلقائياً. اتركها على وضعها الافتراضي؛ إيقافها لا يحسّن الأداء بشكل ملحوظ.'
    r_win_manual = 'خدمة من ويندوز تعمل عند الحاجة فقط، ولا تستهلك موارد وهي متوقفة.'
    r_3p_disabled = 'خدمة تابعة لبرنامج مثبّت، وهي معطّلة أصلاً.'; r_3p_manual = 'خدمة تابعة لبرنامج مثبّت تعمل عند الحاجة فقط.'
    r_3p_auto = 'خدمة تابعة لبرنامج مثبّت ({0}) تعمل تلقائياً مع كل إقلاع. إن كنت لا تستخدم هذا البرنامج كثيراً اجعلها (يدوي).'
    r_startup = 'برنامج يبدأ مع ويندوز ويزيد زمن الإقلاع. إن لم تكن تحتاجه فور تشغيل الجهاز عطّله وافتحه يدوياً عند الحاجة.'
    r_task_win = 'مهمة صيانة من ويندوز.'; r_task_3p = 'مهمة مجدولة تابعة لبرنامج مثبّت (غالباً للتحديث أو الإحصاءات). عطّلها إن لم تعرف فائدتها.'
    m_no_changes = 'لا توجد تغييرات مسجّلة للاستعادة.'
    m_restore_confirm = "سيتم إرجاع {0} عنصر إلى حالته الأصلية قبل أي تغيير من البرنامج.`n`nهل تريد المتابعة؟"
    m_need_admin = 'هذا الإجراء يتطلب تشغيل البرنامج كمسؤول.'
    m_restored = 'تمت استعادة {0} تغيير/تغييرات.'; m_restore_failed = 'تعذّرت استعادة:'
    m_restore_kept = "`n`nبقيت {0} تغييرات في السجل لم تُسترجع، يمكنك المحاولة مرة أخرى لاحقاً."
    m_tamper = "`n`nتم تجاهل {0} سجل غير صالح أو قد يكون معدّلاً (حماية)."
    m_sc_err = 'تعذّر تغيير نوع تشغيل الخدمة ({0}). رمز الخطأ {1}. {2}'
    m_bad_target = 'تم رفض الإجراء: بيانات العنصر غير صالحة.'
    m_crit_confirm = "«{0}» مصنّف كعنصر مهم للنظام.`n{1}`n`nهل أنت متأكد أنك تريد المتابعة؟"
    m_crit_blocked = "«{0}» عنصر مهم ولا يُنصح بإيقافه:`n{1}`n`nإذا كنت متأكداً فعّل (وضع الخبير) أولاً."
    m_confirm_each = "هل تريد تطبيق «{1}» على «{0}»؟`n`n(يمكنك إيقاف هذا التأكيد من الإعدادات)"
    m_done = 'تم: {0} ← {1}. (تجده في «ما عطّلته أنا»)'; m_done_plain = 'تم: {0} ← {1}.'
    m_action_failed = "تعذّر تنفيذ الإجراء على «{0}»:`n{1}"
    m_bulk_none = 'لم تحدد أي عنصر. استخدم مربعات التحديد في العمود الأول.'
    m_bulk_allcrit = 'كل العناصر المحددة مصنّفة (مهم) ولن يتم تعطيلها إلا في وضع الخبير.'
    m_bulk_more = "`n... و{0} عنصر آخر"
    m_bulk_note = "`n`n• برامج بدء التشغيل والمهام: ستُعطّل.`n• الخدمات (يُنصح بإيقافه/مشبوه): ستُعطّل.`n• باقي الخدمات: ستصبح (يدوي) لتعمل فقط عند الحاجة."
    m_bulk_excluded = "`n• تم استبعاد {0} عنصر مهم."
    m_bulk_confirm = "سيتم تطبيق التغييرات على {0} عنصر:`n`n{1}{2}`n`nكل التغييرات تُسجّل ويمكن التراجع عنها. متابعة؟"
    m_mine_confirm = "سيتم إرجاع {0} عنصر إلى حالته قبل أن تعطّله:`n`n{1}`n`nمتابعة؟"
    m_bulk_progress = 'جارٍ التطبيق {0}/{1}: {2}'; m_bulk_done = 'تم تطبيق التغيير على {0} عنصر.'; m_bulk_failed = "`n`nتعذّر على {0}:`n{1}"
    m_bulk_reboot = "`n`nأعد تشغيل الجهاز ليظهر الأثر الكامل على سرعة الإقلاع، ثم قارن الزمن في «سرعة الإقلاع»."; m_bulk_status = 'تم تطبيق {0} تغيير.'; m_protected = 'عنصر مهم (محمي)'
    m_rp_admin = 'إنشاء نقطة استعادة يتطلب صلاحيات المسؤول.'; m_rp_working = 'جارٍ إنشاء نقطة استعادة للنظام... (قد يستغرق دقيقة)'
    m_rp_note = "ملاحظة من ويندوز:`n{0}`n`n(ويندوز يسمح بنقطة استعادة واحدة كل 24 ساعة افتراضياً)"; m_rp_ok = 'تم إنشاء نقطة الاستعادة بنجاح.'
    m_rp_fail = "تعذّر إنشاء نقطة الاستعادة:`n{0}`n`nتأكد من تفعيل (حماية النظام) من: لوحة التحكم ← النظام ← حماية النظام."; m_rp_fail_status = 'تعذّر إنشاء نقطة الاستعادة'
    m_expert = "وضع الخبير يسمح بتعطيل خدمات وبرامج مهمة للنظام، وقد يؤدي ذلك لتوقف الإنترنت أو الصوت أو الحماية أو حتى عدم الإقلاع.`n`nهل تريد تفعيله؟"
    m_selected = 'تم تحديد {0} عنصر. راجعها ثم اضغط زر التطبيق.'
    m_report_saved = 'تم حفظ التقرير: {0}'; m_csv_saved = 'تم حفظ الملف: {0}'; m_start_error = "حدث خطأ أثناء تشغيل البرنامج:`n`n{0}`n`n{1}"
    m_vt_nofile = 'الملف غير موجود على الجهاز، لذلك لا يمكن فحصه.'; m_vt_hashing = 'جارٍ حساب بصمة الملف…'; m_vt_opened = 'فُتح تقرير VirusTotal للبصمة {0}…'
    m_demo = 'وضع تجريبي: لم يتغيّر أي شيء في جهازك.'
    set_title = 'الإعدادات'; set_lang = 'اللغة'; set_theme = 'المظهر'; set_accent = 'لون التمييز'
    theme_light = 'فاتح'; theme_dark = 'داكن'; theme_midnight = 'أسود'; theme_system = 'حسب ويندوز'
    acc_blue = 'أزرق'; acc_indigo = 'نيلي'; acc_violet = 'بنفسجي'; acc_pink = 'وردي'; acc_orange = 'برتقالي'; acc_green = 'أخضر'; acc_teal = 'فيروزي'; acc_slate = 'رمادي'
    set_general = 'عام'; set_showwin = 'إظهار خدمات ويندوز المحايدة افتراضياً'; set_confirm = 'طلب تأكيد قبل كل تعطيل فردي'
    set_data = 'فتح مجلد البيانات'; set_clear_mine = 'مسح قائمة «ما عطّلته أنا»'; save = 'حفظ'; cancel = 'إلغاء'
    set_clear_confirm = "سيتم مسح القائمة فقط، ولن يتغيّر أي شيء في جهازك (العناصر تبقى معطّلة).`n`nمتابعة؟"
    set_note = 'تغيير اللغة يعيد الفحص، وتغيير المظهر أو اللون يُطبَّق فوراً.'
    rep_title = 'تقرير مِنظار (BootLens)'; rep_meta = 'التاريخ: {0} — إجمالي العناصر: {1}'
    font_size = 'حجم الخط'; zoom_tip = 'تكبير / تصغير الخط (أو Ctrl + عجلة الفأرة، أو Ctrl و + / -)'; zoom_status = 'حجم الخط: {0}%'
    google = 'Google'; google_tip = 'ابحث في Google عن النص المكتوب (أو اضغط Enter داخل خانة البحث)'; g_query = '{0} ويندوز هل يمكن إيقافه'
    cm_google = 'ابحث عنه في Google'; cm_copy_name = 'نسخ الاسم'; cm_copy_path = 'نسخ المسار'; cm_open = 'فتح موقع الملف'; cm_vt = 'فحص في VirusTotal'; cm_win = 'فتح في ويندوز'
    boot_last = 'آخر إقلاع'; boot_avg = 'متوسط آخر {1} مرات: {0}'
    boot_up = 'يعمل منذ {0}'; boot_faster = '▼ أسرع بـ {0}% من المعتاد'; boot_slower = '▲ أبطأ بـ {0}% من المعتاد'; sec = 'ث'
    boot_tip = 'الوقت من تسجيل الدخول حتى يهدأ المعالج والقرص ويصبح الجهاز جاهزاً. يقيسه مِنظار مع كل إقلاع إذا كانت المتابعة مفعّلة.'
    span_dh = '{0} يوم و{1} ساعة'; span_hm = '{0} ساعة و{1} دقيقة'; span_m = '{0} دقيقة'
    about_desc = 'يجمع كل ما يعمل في الخلفية ومع تشغيل الجهاز في مكان واحد، ويصنّفه حسب الأهمية، ويخبرك بما يمكن إيقافه بأمان.'
    about_privacy = 'الخصوصية والأمان'; about_p1 = 'لا يتصل بالإنترنت ولا يجمع أي بيانات عنك.'; about_p2 = 'كل بياناته محفوظة على جهازك فقط.'; about_p3 = 'كل تغيير يُسجَّل ويمكن إرجاعه بضغطة.'
    about_by = 'تطوير: {0}'; about_ver = 'الإصدار {0}'; about_license = 'برنامج مفتوح المصدر — رخصة MIT'; about_github = 'صفحة GitHub'; close = 'إغلاق'
}

$script:StrEn = @{
    app_title = 'BootLens'; win_title = 'BootLens'
    rescan = 'Rescan'; settings = 'Settings'; about = 'About'
    nav_views = 'VIEWS'; nav_tools = 'TOOLS'; nav_boot = 'BOOT SPEED'
    view_all = 'All items'; view_mine = 'Disabled by me'; view_new = 'Recently added'
    page_all_sub = 'Every service, startup program and scheduled task, sorted by how important it is — and every change can be undone.'
    page_mine_sub = 'Everything you turned off from the app, in one place — restore any item in one click.'
    page_new_sub = 'Things that added themselves to startup or changed in the last {0} days. Malware adds itself here, so review them.'
    banner = 'Limited rights: you can only change your own startup programs. Services and tasks need administrator rights.'
    banner_user = 'The app is running under a different administrator account than yours, so the startup programs of your own account may not be shown.'
    demo_banner = 'Demo mode: the data is sample data and nothing on your PC will change.'
    run_admin = 'Run as administrator'
    card_susp = 'Suspicious'; card_disable = 'Safe to disable'; card_optional = 'Depends on usage'; card_critical = 'Important'; card_neutral = 'No impact'
    filters = 'Filters'; filters_tip = 'More filters and Expert mode'
    card_sub = '{0} active'
    search_ph = 'Search by name, publisher or path…'; search_tip = 'Enter: search Google  •  Esc: clear  •  Ctrl+F: jump here'
    kind_all = 'All'; kind_svc = 'Services'; kind_startup = 'Startup'; kind_task = 'Tasks'
    active_only = 'Active only'; show_win = 'Neutral Windows services'; expert = 'Expert mode'
    expert_tip = 'Allows disabling items classified as Important. Only enable it if you know what you are doing.'
    sel_rec = 'Select recommended'; sel_all = 'Select all'; clear_sel = 'Clear selection'
    apply = 'Apply to selected'; apply_mine = 'Restore selected'
    restore_point = 'Create restore point'; undo_all = 'Undo all changes'; report = 'HTML report'; csv = 'Export CSV (Excel)'
    col_cat = 'Category'; col_kind = 'Type'; col_name = 'Name'; col_status = 'Status'; col_start = 'Startup'; col_pub = 'Publisher'; col_mem = 'Memory'; col_why = 'Why?'; col_date = 'Disabled on'; col_id = 'Id'; col_path = 'Path'; col_sig = 'Signature'
    details_hint = 'Select an item in the table to see its details and available actions.'
    lbl_cmd = 'Command:'; lbl_loc = 'Location:'; lbl_sig = 'Signature:'; mine_badge = 'You disabled it on {0}'; mine_tip = 'You disabled it from the app'
    new_badge = 'NEW'; changed_badge = 'CHANGED'; new_note = 'First seen on {0}'; changed_note = 'The program it runs changed on {0}'
    b_disable = 'Disable'; b_enable = 'Enable'; b_manual = 'Manual'; b_manual_tip = 'The service runs only when a program needs it'
    b_auto = 'Automatic'; b_stop = 'Stop now'; b_start = 'Start now'; b_open = 'File location'; b_web = 'Google'; b_web_tip = 'Google: search to find out what it is'; b_revert = 'Restore original'
    b_vt = 'VirusTotal'; b_vt_tip = 'VirusTotal: computes the file SHA-256 hash and opens its VirusTotal report. The file itself is not uploaded.'
    b_win = 'Open in Windows'; b_win_tip = 'Open in Windows — where it lives: Services, Registry Editor, the Startup folder or Task Scheduler.'
    ready = 'Ready'; mode_admin = 'Administrator'; mode_limited = 'Limited rights'; mode_demo = 'Demo mode'
    cat_suspicious = 'Suspicious — check it'; cat_disable = 'Safe to disable'; cat_optional = 'Depends on usage'; cat_critical = 'Important — keep it'; cat_neutral = 'No impact — leave it'
    dly = '≈ {0} s'; dly_tiny = 'under 0.1 s'; dly_tip = 'Delays your boot by {0} ({1} impact). {2}. Median of the last {3} boot(s).'; dly_line = 'Delays your boot by {0} out of {1} — {2}'
    dly_rest = 'Your programs take {0} of {1}. The rest is Windows itself, such as updates and security.'
    dly_save = 'Turning off what is recommended could save {0} of {1}.'; sum_save = '{0} active items are safe to turn off, which could save {1} at every boot. Click "Select recommended" to start.'; sel_save = '{0} selected — expected saving {1} per boot'
    col_impact = 'Boot delay'; imp_high = 'High'; imp_medium = 'Medium'; imp_low = 'Low'; imp_detail = 'CPU {0} s · disk {1} MB'; imp_line = 'Startup impact: {0} — {1} (boot of {2})'
    r_own = 'BootLens'' own task: measures each boot and alerts you. Turn it off in Settings.'
    mon_enable = 'Turn on'; mon_later = 'Not now (find it in Settings)'; mon_later_s = 'You can turn on monitoring later in Settings.'; mon_task = 'BootLens: measures each boot and alerts you when a program joins startup.'
    mon_pitch = 'Turn on monitoring: BootLens measures each boot, finds what slows it down, and alerts you when a program adds itself to startup.'
    mon_on = 'Monitoring is on. Measuring starts with the next boot.'; mon_off = 'Monitoring is off and its task was removed.'; mon_fail = 'Could not change monitoring:'; mon_other = 'BootLens is running as a different administrator account. Monitoring must be turned on from your own account.'
    set_mon = 'Automatic monitoring: boot measurements and alerts'; set_mon_d = 'Runs for seconds after sign-in and every 30 minutes, then closes. Normal rights, no internet, nothing stays in the background.'
    boot_na_off = 'Windows has not measured your boot lately. Turn on monitoring and BootLens will.'; boot_na_wait = 'Measuring starts with the next boot.'; boot_open = 'Boot report'
    cmp_card_faster = '▼ {0} faster since your changes'; cmp_card_slower = '▲ {0} slower since your changes'
    br_title = 'Boot report'; br_since = 'Since you turned programs off in BootLens'; br_before = 'Before your changes'; br_after = 'After'; br_mark = 'Your changes'
    br_faster = '{0} faster'; br_slower = '{0} slower'; br_same = 'No clear difference'; br_detail = 'From {0} to {1} ({2}%), comparing {3} boots before the changes with {4} after.'; br_early = 'This is an early result. It gets more reliable after a few boots.'
    br_wait = 'Restart your PC'; br_wait_s = 'After the next boot, a before and after comparison appears here.'
    br_nobefore = 'There is no measurement from before your changes, so they cannot be compared. The effect of anything you turn off from now on will show here.'; br_nochange = 'When you turn programs off, a before and after comparison appears here.'
    br_empty = 'No measurements yet'; br_empty_on = 'Monitoring is on. The first measurement appears after the next boot.'; br_empty_off = 'Turn on monitoring below, then restart your PC.'
    br_plot_own = 'Seconds from sign-in until the PC is ready'; br_plot_win = 'Boot time in seconds, measured by Windows'
    br_top = 'Heaviest on your boot'; br_sort = 'Show in the table'; br_none_on = 'The list appears after the next boot.'; br_none_off = 'Turn on monitoring to see which programs slow your boot.'
    k_store = 'Store app'; loc_store = 'Microsoft Store'; sig_store = 'From the Microsoft Store ✔'
    m_policy = 'This item is controlled by a policy set by your administrator and cannot be changed here.'; m_svc_slow = 'The service did not respond in time. Rescan in a moment to see its state.'
    m_running = 'BootLens is already running. Look for its window on the taskbar.'; yes = 'Yes'; no = 'No'; ok = 'OK'
    sum_mem = '{0} active items are safe to turn off. They use about {1} MB of memory right now. Click "Select recommended" to start.'
    sum_some = '{0} active items are safe to turn off. Click "Select recommended" to start.'; sum_clean = 'Great! Nothing active needs to be turned off.'
    details_close = 'Close details (Esc)'; upd_check = 'Check for updates'; upd_tip = 'Opens the latest release page in your browser. The app itself never goes online.'
    k_service = 'Service'; k_startup = 'Startup'; k_task = 'Scheduled task'
    sm_Auto = 'Automatic'; sm_DelayedAuto = 'Automatic (delayed)'; sm_Manual = 'Manual'; sm_Disabled = 'Disabled'; sm_Boot = 'System (boot)'; sm_System = 'System (boot)'; sm_Unknown = 'Unknown'
    st_Running = 'Running'; st_Stopped = 'Stopped'; st_Paused = 'Paused'; st_other = 'Changing'
    su_enabled = 'Enabled at startup'; su_disabled = 'Disabled'; su_running = 'Running now'; su_notrunning = 'Not running'
    t_running = 'Running'; t_ready = 'Ready'; t_disabled = 'Disabled'; t_enabled = 'Enabled'; t_notrigger = 'No trigger'; t_other = 'Other trigger'; t_com = '(COM action)'
    tr_logon = 'At log on'; tr_boot = 'At startup'; tr_daily = 'Daily'; tr_weekly = 'Weekly'; tr_time = 'At a set time'; tr_idle = 'When idle'; tr_event = 'On an event'; tr_session = 'On session change'; tr_reg = 'On registration'
    sig_windows = 'Windows component'; unknown = 'Unknown'; file_missing = 'File not found'
    sig_ok = 'Digitally signed ✔'; sig_none = 'Not signed ✖'; sig_bad = 'Invalid signature ({0})'; sig_err = 'Could not verify signature'
    loc_services = 'Windows Services (services.msc)'; loc_hkcu = 'Registry — current user (HKCU\...\Run)'; loc_hklm = 'Registry — all users (HKLM\...\Run)'; loc_wow = 'Registry — 32-bit apps (HKLM\WOW6432Node\...\Run)'
    loc_fuser = 'Startup folder — current user'; loc_fall = 'Startup folder — all users'; loc_task = 'Task Scheduler: '
    scan_title = 'Scanning…'
    scan_procs = 'Reading running processes...'; scan_svcs = 'Scanning services... {0}/{1}'; scan_startup = 'Scanning startup programs...'; scan_tasks = 'Scanning scheduled tasks...'; scan_icons = 'Loading program icons...'
    scan_done = 'Scan complete: {0} services, {1} startup programs, {2} scheduled tasks.'; scan_pending = ' — {0} recorded change(s) can be undone'; scan_new = ' — {0} recently added'; scan_err = 'An error occurred while scanning:'
    showing = 'Showing {0} of {1}'; filter_cat = ' — Category: {0} (click the card again to clear)'
    empty_mine_t = 'Nothing disabled yet'; mine_empty = 'Anything you disable from the app shows up here with its date, so you can find it and restore it easily.'
    empty_new_t = 'Nothing new'; new_empty = 'BootLens remembers what it saw on every scan and tells you here when a program adds itself to startup, to scheduled tasks or as a service.'
    new_first = 'This is the first scan, so the current state was saved as a baseline. From the next scan on, anything new that adds itself will show up here.'
    empty_search_t = 'No results'; empty_search = 'Try another word, or press Enter to search Google for it.'
    r_temp = 'Runs from a temporary (Temp) folder — common malware behaviour. Scan it with an antivirus.'
    r_odd = 'Runs from an unusual folder for programs (Public / Downloads / Recycle Bin).'
    r_network = 'Runs from a network location, not from this PC. That is unusual for programs, so make sure you know it.'
    r_hidden = 'Hidden or encoded PowerShell/script command — a technique often used by malware. Check it.'
    r_unsigned = 'Unsigned file with no company name running from AppData. Make sure you know where it came from.'
    r_missing = 'The file it points to does not exist — probably leftovers of an uninstalled program. Safe to disable.'
    r_win_auto = 'Windows service that starts automatically. Leave it at its default; stopping it gives no noticeable speed-up.'
    r_win_manual = 'Windows service that runs only when needed and uses no resources while stopped.'
    r_3p_disabled = 'Service of an installed program; it is already disabled.'; r_3p_manual = 'Service of an installed program that runs only when needed.'
    r_3p_auto = 'Service of an installed program ({0}) that starts with every boot. If you rarely use that program, set it to Manual.'
    r_startup = 'Program that starts with Windows and adds to boot time. If you do not need it right after boot, disable it and open it manually.'
    r_task_win = 'Windows maintenance task.'; r_task_3p = 'Scheduled task of an installed program (usually updates or statistics). Disable it if you do not know what it does.'
    m_no_changes = 'There are no recorded changes to undo.'
    m_restore_confirm = "{0} item(s) will go back to their original state, before any change made here.`n`nContinue?"
    m_need_admin = 'This action requires running the app as administrator.'
    m_restored = '{0} change(s) reverted.'; m_restore_failed = 'Could not revert:'
    m_restore_kept = "`n`n{0} change(s) could not be reverted and were kept in the log so you can try again later."
    m_tamper = "`n`n{0} invalid or possibly tampered record(s) were ignored (protection)."
    m_sc_err = 'Could not change the startup type of service ({0}). Error code {1}. {2}'
    m_bad_target = 'Action refused: the item data is not valid.'
    m_crit_confirm = "'{0}' is classified as important for the system.`n{1}`n`nAre you sure you want to continue?"
    m_crit_blocked = "'{0}' is important and should not be stopped:`n{1}`n`nIf you are sure, turn on Expert mode first."
    m_confirm_each = "Apply '{1}' to '{0}'?`n`n(You can turn off this confirmation in Settings)"
    m_done = 'Done: {0} → {1}. (You will find it in "Disabled by me")'; m_done_plain = 'Done: {0} → {1}.'
    m_action_failed = "Could not perform the action on '{0}':`n{1}"
    m_bulk_none = 'No items selected. Use the check boxes in the first column.'
    m_bulk_allcrit = 'All selected items are classified as Important and will only be disabled in Expert mode.'
    m_bulk_more = "`n... and {0} more"
    m_bulk_note = "`n`n• Startup programs and tasks: will be disabled.`n• Services (recommended / suspicious): will be disabled.`n• Other services: will be set to Manual so they run only when needed."
    m_bulk_excluded = "`n• {0} important item(s) were excluded."
    m_bulk_confirm = "Changes will be applied to {0} item(s):`n`n{1}{2}`n`nEvery change is recorded and can be undone. Continue?"
    m_mine_confirm = "{0} item(s) will be returned to the state they had before you disabled them:`n`n{1}`n`nContinue?"
    m_bulk_progress = 'Applying {0}/{1}: {2}'; m_bulk_done = 'Change applied to {0} item(s).'; m_bulk_failed = "`n`nFailed for {0}:`n{1}"
    m_bulk_reboot = "`n`nRestart the PC to see the full effect on boot time, then compare it under Boot speed."; m_bulk_status = '{0} change(s) applied.'; m_protected = 'important item (protected)'
    m_rp_admin = 'Creating a restore point requires administrator rights.'; m_rp_working = 'Creating a system restore point... (may take a minute)'
    m_rp_note = "Note from Windows:`n{0}`n`n(By default Windows allows one restore point every 24 hours)"; m_rp_ok = 'Restore point created successfully.'
    m_rp_fail = "Could not create a restore point:`n{0}`n`nMake sure System Protection is turned on: Control Panel → System → System Protection."; m_rp_fail_status = 'Could not create a restore point'
    m_expert = "Expert mode lets you disable services and programs that are important to the system. That can break internet, sound, security or even booting.`n`nTurn it on?"
    m_selected = '{0} item(s) selected. Review them, then press the apply button.'
    m_report_saved = 'Report saved: {0}'; m_csv_saved = 'File saved: {0}'; m_start_error = "An error occurred while starting the app:`n`n{0}`n`n{1}"
    m_vt_nofile = 'The file is not on this PC, so it cannot be checked.'; m_vt_hashing = 'Computing the file hash…'; m_vt_opened = 'Opened the VirusTotal report for hash {0}…'
    m_demo = 'Demo mode: nothing on your PC was changed.'
    set_title = 'Settings'; set_lang = 'Language'; set_theme = 'Theme'; set_accent = 'Accent color'
    theme_light = 'Light'; theme_dark = 'Dark'; theme_midnight = 'Black'; theme_system = 'Follow Windows'
    acc_blue = 'Blue'; acc_indigo = 'Indigo'; acc_violet = 'Violet'; acc_pink = 'Pink'; acc_orange = 'Orange'; acc_green = 'Green'; acc_teal = 'Teal'; acc_slate = 'Graphite'
    set_general = 'General'; set_showwin = 'Show neutral Windows services by default'; set_confirm = 'Ask for confirmation before each single disable'
    set_data = 'Open data folder'; set_clear_mine = 'Clear the "Disabled by me" list'; save = 'Save'; cancel = 'Cancel'
    set_clear_confirm = "Only the list will be cleared; nothing on your PC changes (the items stay disabled).`n`nContinue?"
    set_note = 'Changing the language rescans; theme and color changes apply right away.'
    rep_title = 'BootLens report'; rep_meta = 'Date: {0} — Total items: {1}'
    font_size = 'Text size'; zoom_tip = 'Text size (or Ctrl + mouse wheel, or Ctrl and + / -)'; zoom_status = 'Text size: {0}%'
    google = 'Google'; google_tip = 'Search Google for the typed text (or press Enter in the search box)'; g_query = '{0} windows should I disable it'
    cm_google = 'Search Google for it'; cm_copy_name = 'Copy name'; cm_copy_path = 'Copy path'; cm_open = 'Open file location'; cm_vt = 'Check on VirusTotal'; cm_win = 'Open in Windows'
    boot_last = 'Last boot'; boot_avg = 'Average of last {1}: {0}'
    boot_up = 'Up for {0}'; boot_faster = '▼ {0}% faster than usual'; boot_slower = '▲ {0}% slower than usual'; sec = 's'
    boot_tip = 'The time from sign-in until the processor and disk settle and the PC is ready. BootLens measures it at every boot when monitoring is on.'
    span_dh = '{0}d {1}h'; span_hm = '{0}h {1}m'; span_m = '{0}m'
    about_desc = 'Brings everything that runs in the background or at startup into one place, sorts it by importance and tells you what is safe to turn off.'
    about_privacy = 'Privacy & safety'; about_p1 = 'No internet connection and no data collection.'; about_p2 = 'All of its data stays on your PC.'; about_p3 = 'Every change is recorded and can be undone in one click.'
    about_by = 'Made by {0}'; about_ver = 'Version {0}'; about_license = 'Open source — MIT License'; about_github = 'GitHub page'; close = 'Close'
}

function T([string]$k) {
    $v = $script:Str[$k]
    if ($null -eq $v) { $v = $script:StrAr[$k] }
    if ($null -eq $v) { return $k }
    return $v
}

$script:CatOrder = @{ suspicious = 0; disable = 1; optional = 2; critical = 3; neutral = 4 }
$script:NewDays = 14

function Initialize-Language {
    $script:IsAr = ($script:Settings.Language -ne 'en')
    $script:Str = if ($script:IsAr) { $script:StrAr } else { $script:StrEn }
    $script:LangKey = if ($script:IsAr) { 'ar' } else { 'en' }
    $script:AppName = T 'app_title'
    $script:CatText = @{}
    foreach ($c in $script:CatOrder.Keys) { $script:CatText[$c] = T "cat_$c" }
    $script:KindText = @{ service = T 'k_service'; startup = T 'k_startup'; task = T 'k_task' }
}

# ======================================================================
#  الألوان / Themes & accent colors
# ======================================================================
function Test-SystemDark {
    try { return ((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) } catch { return $false }
}
# يمزج لونين / blends two #RRGGBB colours (t = 0..1)
function Get-MixedColor([string]$A, [string]$B, [double]$T) {
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $f = { param($x, $y) [int][Math]::Round($x + ($y - $x) * $T) }
    return ('#{0:X2}{1:X2}{2:X2}' -f (& $f $ca.R $cb.R), (& $f $ca.G $cb.G), (& $f $ca.B $cb.B))
}
function Initialize-Theme {
    $mode = switch ($script:Settings.Theme) { 'dark' { 'dark' } 'midnight' { 'midnight' } 'light' { 'light' } default { if (Test-SystemDark) { 'dark' } else { 'light' } } }
    $script:IsDark = ($mode -ne 'light')
    $base = switch ($mode) {
        'light' { @{
            Bg = '#F3F5F9'; Sidebar = '#FAFBFD'; Surface = '#FFFFFF'; Surface2 = '#F4F6FA'; SegOn = '#FFFFFF'; Hover = '#EEF1F6'; Border = '#E3E7EE'; Border2 = '#D3D9E3'; Divider = '#EEF1F5'
            Text = '#0F172A'; Muted = '#5B6B82'; Subtle = '#94A3B8'; Thumb = '#CBD3DF'; Shadow = '#1E293B'; ShadowOp = '0.08' } }
        'dark' { @{
            Bg = '#0D1117'; Sidebar = '#10151C'; Surface = '#151B24'; Surface2 = '#1B222D'; SegOn = '#2A3342'; Hover = '#1F2733'; Border = '#242D3A'; Border2 = '#323C4B'; Divider = '#1E2631'
            Text = '#E6EAF0'; Muted = '#9AA6B8'; Subtle = '#687588'; Thumb = '#364152'; Shadow = '#000000'; ShadowOp = '0.4' } }
        default { @{
            Bg = '#000000'; Sidebar = '#070708'; Surface = '#0C0C0E'; Surface2 = '#141417'; SegOn = '#26262C'; Hover = '#18181C'; Border = '#1E1E23'; Border2 = '#2C2C33'; Divider = '#17171B'
            Text = '#EDEDF2'; Muted = '#A1A1AA'; Subtle = '#6E6E78'; Thumb = '#2E2E35'; Shadow = '#000000'; ShadowOp = '0.6' } }
    }
    $cat = if (-not $script:IsDark) { @{
            SuspBg = '#FEE2E2'; SuspFg = '#B91C1C'; SuspDot = '#EF4444'; DisBg = '#FFEDD5'; DisFg = '#C2410C'; DisDot = '#F97316'
            OptBg = '#FEF3C7'; OptFg = '#A16207'; OptDot = '#EAB308'; CritBg = '#DCFCE7'; CritFg = '#15803D'; CritDot = '#22C55E'
            NeuBg = '#EEF2F6'; NeuFg = '#475569'; NeuDot = '#94A3B8'
            MineBg = '#EDE9FE'; MineFg = '#5B21B6'; NewBg = '#E0F2FE'; NewFg = '#075985'
            WarnBg = '#FFF7E6'; WarnFg = '#92400E'; WarnBorder = '#F5C26B' }
    } else { @{
            SuspBg = '#3A1416'; SuspFg = '#FCA5A5'; SuspDot = '#EF4444'; DisBg = '#3A2012'; DisFg = '#FDBA74'; DisDot = '#F97316'
            OptBg = '#33290F'; OptFg = '#FDE68A'; OptDot = '#EAB308'; CritBg = '#0F2E1D'; CritFg = '#86EFAC'; CritDot = '#22C55E'
            NeuBg = '#222A36'; NeuFg = '#CBD5E1'; NeuDot = '#64748B'
            MineBg = '#2A1D4D'; MineFg = '#C4B5FD'; NewBg = '#0B2A3C'; NewFg = '#7DD3FC'
            WarnBg = '#2B210C'; WarnFg = '#FCD34D'; WarnBorder = '#6B4E16' }
    }
    $a = $script:Accents[$script:Settings.Accent]; if (-not $a) { $a = $script:Accents.blue }
    $soft = if ($script:IsDark) { 0.26 } else { 0.11 }
    $script:C = $base + $cat + @{
        Accent = $a; OnAccent = '#FFFFFF'; AccentHover = (Get-MixedColor $a '#000000' 0.14)
        AccentSoft = (Get-MixedColor $base.Surface $a $soft); AccentSoft2 = (Get-MixedColor $base.Surface $a ($soft / 2))
        AccentText = $(if ($script:IsDark) { Get-MixedColor $a '#FFFFFF' 0.45 } else { Get-MixedColor $a '#000000' 0.08 })
       
        Danger = '#DC2626'; DangerHover = '#B91C1C'; Good = '#15803D'; GoodHover = '#166534'; Mine = '#7C3AED'; MineHover = '#6D28D9'; New = '#0284C7'
        Overlay = '#B3' + $base.Bg.Substring(1)
    }
}


# ======================================================================
#  قاعدة المعرفة / Knowledge base
#  الصيغة / Format:   type: key >> category >> سبب عربي >> English reason
#   svc: service names (comma separated)   task: full task path   pat: regex
#  rules-custom.txt بجانب البرنامج له الأولوية (السبب الإنجليزي اختياري) / has priority (English reason optional)
# ======================================================================
$script:BuiltinRules = @'
# ===================== critical =====================
svc: RpcSs, RpcEptMapper, DcomLaunch >> critical >> من أساسيات ويندوز (RPC/DCOM). إيقافها يمنع النظام من العمل أصلاً. >> Core of Windows (RPC/DCOM). Stopping it breaks the whole system.
svc: LSM, SamSs, ProfSvc, UserManager >> critical >> مسؤولة عن تسجيل الدخول والحسابات وملفات المستخدم وقائمة ابدأ. >> Handles sign-in, accounts, user profiles and the Start menu.
svc: EventLog >> critical >> سجل أحداث النظام؛ تعتمد عليه خدمات وبرامج كثيرة وأدوات حل المشاكل. >> System event log; many services, apps and troubleshooters depend on it.
svc: PlugPlay, DeviceInstall, DeviceAssociationService >> critical >> التعرف على الأجهزة الموصّلة وتثبيت تعريفاتها. >> Detects connected devices and installs their drivers.
svc: Power >> critical >> إدارة الطاقة والسكون والبطارية. >> Power, sleep and battery management.
svc: Schedule >> critical >> جدولة المهام؛ النظام نفسه يعتمد عليها في الصيانة والتحديث. >> Task Scheduler; Windows itself relies on it for maintenance and updates.
svc: Winmgmt >> critical >> WMI: واجهة إدارة النظام، تحتاجها برامج كثيرة (ومنها هذا البرنامج). >> WMI: system management interface used by many apps (including this one).
svc: CryptSvc, KeyIso >> critical >> التشفير والتحقق من التواقيع الرقمية والشهادات. >> Cryptography, digital signatures and certificates.
svc: BFE, mpssvc >> critical >> جدار حماية ويندوز. إيقافها يعرّض جهازك للاختراق. >> Windows Firewall. Stopping it exposes your PC to attacks.
svc: WinDefend, WdNisSvc, SecurityHealthService, wscsvc, Sense, SgrmBroker, webthreatdefsvc, webthreatdefusersvc, MDCoreSvc >> critical >> حماية ويندوز ومكافحة الفيروسات. >> Windows Security and antivirus protection.
svc: Dhcp, Dnscache, nsi, NlaSvc, netprofm, Netman, Wcmsvc, WinHttpAutoProxySvc, Netlogon >> critical >> أساسيات الشبكة والإنترنت. إيقافها يقطع الاتصال غالباً. >> Networking basics. Stopping it usually cuts your internet.
svc: WlanSvc >> critical >> الاتصال بشبكات الواي فاي. >> Connects to Wi-Fi networks.
svc: LanmanWorkstation >> critical >> الوصول للمجلدات والطابعات المشتركة، وتعتمد عليها خدمات شبكية أخرى. >> Access to shared folders and printers; other network services depend on it.
svc: AudioSrv, AudioEndpointBuilder >> critical >> الصوت. إيقافها يُسكت الجهاز بالكامل. >> Sound. Stopping it mutes the whole PC.
svc: Themes >> critical >> مظهر الواجهة؛ إيقافها لا يسرّع الجهاز فعلياً ويخرب الشكل. >> Visual themes; stopping it does not speed anything up and breaks the look.
svc: gpsvc >> critical >> تطبيق سياسات النظام والأمان. >> Applies system and security policies.
svc: BrokerInfrastructure, SystemEventsBroker, TimeBrokerSvc, CoreMessagingRegistrar, StateRepository, EventSystem, SENS >> critical >> بنية تحتية للنظام وقائمة ابدأ والتطبيقات. >> System infrastructure for the Start menu and apps.
svc: AppXSvc, ClipSVC, LicenseManager, AppReadiness >> critical >> تشغيل وتراخيص تطبيقات المتجر (ومنها الآلة الحاسبة والصور والإعدادات). >> Runs and licenses Store apps (Calculator, Photos, Settings...).
svc: TokenBroker, wlidsvc, VaultSvc >> critical >> تسجيل الدخول وحفظ كلمات المرور وحساب مايكروسوفت. >> Sign-in, saved passwords and Microsoft account.
svc: wuauserv, UsoSvc, WaaSMedicSvc, BITS, TrustedInstaller >> critical >> تحديثات ويندوز الأمنية. إيقافها يترك ثغرات بلا إصلاح. >> Windows security updates. Stopping it leaves vulnerabilities unpatched.
svc: msiserver >> critical >> تثبيت وإزالة البرامج (Windows Installer). >> Installs and removes programs (Windows Installer).
svc: Appinfo >> critical >> صلاحيات المسؤول (UAC)؛ بدونها لا تستطيع تشغيل البرامج كمسؤول. >> Administrator elevation (UAC); without it you cannot run apps as admin.
svc: sppsvc >> critical >> تفعيل ويندوز وتراخيصه. >> Windows activation and licensing.
svc: DispBrokerDesktopSvc >> critical >> إعدادات الشاشة والعرض. >> Display settings.
svc: camsvc >> critical >> إدارة أذونات الكاميرا والمايكروفون والموقع للتطبيقات. >> Manages camera, microphone and location permissions for apps.
svc: TextInputManagementService, TabletInputService >> critical >> لوحة المفاتيح وإدخال النصوص وتبديل اللغة ولوحة الإيموجي. >> Keyboard, text input, language switching and the emoji panel.
svc: W32Time >> critical >> ضبط ساعة الجهاز؛ الوقت الخاطئ يسبب أخطاء في المواقع والتحديثات. >> Keeps the clock correct; a wrong time breaks websites and updates.
svc: ClickToRunSvc >> critical >> مطلوبة لتشغيل وتحديث Microsoft Office. >> Required to run and update Microsoft Office.
svc: IntelAudioService >> critical >> جزء من تعريف الصوت من Intel. >> Part of the Intel audio driver.

# ===================== neutral =====================
svc: FontCache >> neutral >> تسرّع عرض الخطوط؛ مفيدة ولا تستهلك شيئاً يُذكر. >> Speeds up font rendering; useful and nearly free.
svc: ShellHWDetection >> neutral >> التشغيل التلقائي عند توصيل فلاشة أو قرص. >> AutoPlay when you plug in a USB drive or disc.
svc: WpnService, WpnUserService >> neutral >> إشعارات ويندوز والتطبيقات. >> Windows and app notifications.
svc: cbdhsvc >> neutral >> سجل الحافظة (Win+V) ومزامنتها. >> Clipboard history (Win+V) and sync.
svc: CDPSvc, CDPUserSvc >> neutral >> منصة الأجهزة المتصلة (الهاتف، المشاركة القريبة). >> Connected devices platform (phone link, nearby sharing).
svc: DusmSvc >> neutral >> قياس استهلاك البيانات. >> Data usage metering.
svc: DPS, WdiServiceHost, WdiSystemHost >> neutral >> التشخيص التلقائي للمشاكل؛ تساعد أداة حل المشاكل. >> Automatic problem diagnosis used by troubleshooters.
svc: hidserv >> neutral >> أزرار الوسائط الخاصة في لوحات المفاتيح والريموت. >> Media keys on keyboards and remotes.
svc: OneSyncSvc >> neutral >> مزامنة البريد والتقويم وجهات الاتصال. >> Syncs mail, calendar and contacts.
svc: StorSvc >> neutral >> إعدادات التخزين ومستشعر التخزين. >> Storage settings and Storage Sense.
svc: seclogon, EFS >> neutral >> تعمل عند الحاجة فقط. >> Runs only when needed.
svc: GoogleChromeElevationService, MicrosoftEdgeElevationService, BraveElevationService >> neutral >> خدمة مساعدة للمتصفح تعمل عند الحاجة فقط. >> Browser helper service that runs only when needed.

# ===================== disable =====================
svc: DiagTrack >> disable >> القياس عن بُعد (Telemetry): ترسل بيانات استخدامك لمايكروسوفت وتستهلك القرص والشبكة. >> Telemetry: sends your usage data to Microsoft and uses disk and network.
svc: dmwappushservice >> disable >> جزء من نظام القياس عن بُعد وجمع البيانات. >> Part of the telemetry / data collection system.
svc: diagnosticshub.standardcollector.service >> disable >> جامع بيانات تشخيصية لأدوات المطورين؛ لا يحتاجه المستخدم العادي. >> Diagnostics collector for developer tools; not needed by normal users.
svc: RemoteRegistry >> disable >> تسمح لجهاز آخر بتعديل السجل عن بُعد — خطر أمني. >> Lets another computer edit your registry remotely — a security risk.
svc: RetailDemo >> disable >> وضع العرض في المحلات التجارية، لا فائدة منه. >> Store demo mode; useless at home.
svc: MapsBroker >> disable >> تحميل وتحديث الخرائط دون اتصال؛ نادراً ما تُستخدم. >> Downloads offline maps; rarely used.
svc: Fax >> disable >> خدمة الفاكس. >> Fax service.
svc: XblAuthManager, XblGameSave, XboxNetApiSvc >> disable >> خدمات Xbox Live — أوقفها إذا كنت لا تلعب ألعاب Xbox / Game Pass. >> Xbox Live services — disable if you do not play Xbox / Game Pass games.
svc: WMPNetworkSvc >> disable >> مشاركة مكتبة Windows Media Player على الشبكة. >> Shares the Windows Media Player library on the network.
svc: WalletService, SEMgrSvc >> disable >> المحفظة والدفع عبر NFC؛ غير مستخدمة على أغلب الأجهزة. >> Wallet and NFC payments; unused on most PCs.
svc: MessagingService >> disable >> رسائل SMS للأجهزة المزوّدة بشريحة اتصال. >> SMS for PCs with a cellular SIM.
svc: wercplsupport >> disable >> لوحة تقارير الأخطاء القديمة. >> Legacy problem reports control panel.
svc: AJRouter >> disable >> توجيه رسائل أجهزة إنترنت الأشياء (AllJoyn)؛ نادراً ما تُستخدم. >> AllJoyn IoT message routing; rarely used.
svc: SharedAccess >> disable >> مشاركة اتصال الإنترنت (ICS) — أوقفها إن لم تشارك الإنترنت من جهازك. >> Internet Connection Sharing — disable if you do not share your connection.
svc: wisvc >> disable >> برنامج Windows Insider (النسخ التجريبية). >> Windows Insider (preview builds) program.
svc: NetTcpPortSharing >> disable >> مشاركة منافذ للبرامج القديمة (.NET)؛ معطّلة افتراضياً. >> Port sharing for old .NET apps; disabled by default.
svc: AdobeARMservice, AdobeUpdateService, AGSService, AGMService >> disable >> خدمات Adobe الخلفية (تحديث/تحقق من الترخيص)؛ تعمل دائماً بلا حاجة. >> Adobe background services (updates / license checks); always running for no reason.

# ===================== optional =====================
svc: Spooler, PrintNotify >> optional >> الطباعة — أوقفها فقط إذا لم يكن لديك طابعة (وهذا يحمي من ثغرات الطباعة). >> Printing — disable only if you have no printer (also protects against print exploits).
svc: bthserv, BTAGService, BthAvctpSvc, BluetoothUserService >> optional >> البلوتوث — أوقفها إن لم تستخدم سماعات أو فأرة أو هاتف بلوتوث. >> Bluetooth — disable if you use no Bluetooth headphones, mouse or phone.
svc: WSearch >> optional >> فهرسة البحث: تسرّع البحث في الملفات لكنها تستهلك القرص؛ أوقفها في الأجهزة الضعيفة ذات القرص HDD. >> Search indexing: faster file search but uses disk; disable on weak PCs with an HDD.
svc: SysMain >> optional >> Superfetch: يسرّع فتح البرامج المعتادة؛ قد يسبب استخدام قرص 100% على HDD القديمة. >> Superfetch: speeds up launching your usual apps; can cause 100% disk on old HDDs.
svc: DoSvc >> optional >> تحسين التسليم: قد يرفع تحديثاتك لأجهزة أخرى. الأفضل إيقاف المشاركة من الإعدادات بدل الخدمة. >> Delivery Optimization may upload updates to other PCs. Better to turn off sharing in Settings.
svc: WbioSrvc >> optional >> البصمة والتعرف على الوجه (Windows Hello). أوقفها إن لم تستخدمها. >> Fingerprint and face sign-in (Windows Hello). Disable if unused.
svc: stisvc, WiaRpc >> optional >> الماسحات الضوئية (سكانر) وبعض الكاميرات. >> Scanners and some cameras.
svc: FrameServer, FrameServerMonitor >> optional >> الكاميرا؛ أوقفها فقط إذا لا تستخدم الكاميرا إطلاقاً. >> Camera; disable only if you never use a camera.
svc: SCardSvr, ScDeviceEnum, SCPolicySvc >> optional >> البطاقات الذكية (بطاقة الهوية، بطاقات العمل). >> Smart cards (ID cards, work badges).
svc: TermService, SessionEnv, UmRdpService >> optional >> سطح المكتب البعيد — أوقفها إن لم تتصل بجهازك عن بُعد (أمان أفضل). >> Remote Desktop — disable if you never connect remotely (better security).
svc: WinRM >> optional >> الإدارة عن بُعد؛ لا يحتاجها المستخدم المنزلي. >> Remote management; home users do not need it.
svc: LanmanServer >> optional >> مشاركة ملفات وطابعات جهازك مع الشبكة. أوقفها إن لم تشارك شيئاً. >> Shares your files and printers on the network. Disable if you share nothing.
svc: lmhosts, SSDPSRV, upnphost, fdPHost, FDResPub >> optional >> اكتشاف أجهزة الشبكة (طابعات/تلفزيونات ذكية). أوقفها إن لم تحتجها. >> Network device discovery (printers / smart TVs). Disable if not needed.
svc: SensorService, SensrSvc, SensorDataService >> optional >> المستشعرات (تدوير الشاشة والسطوع التلقائي) — مهمة في اللابتوبات اللوحية. >> Sensors (auto-rotate, auto-brightness) — important on 2-in-1 laptops.
svc: lfsvc >> optional >> تحديد الموقع الجغرافي للتطبيقات والطقس والخرائط. >> Location for apps, weather and maps.
svc: PhoneSvc, TapiSrv >> optional >> الاتصالات الهاتفية وتطبيق ربط الهاتف. >> Telephony and Phone Link.
svc: WerSvc >> optional >> تقارير الأخطاء لمايكروسوفت؛ إيقافها آمن غالباً. >> Error reporting to Microsoft; usually safe to disable.
svc: PcaSvc >> optional >> مساعد توافق البرامج القديمة. >> Compatibility assistant for old programs.
svc: TrkWks >> optional >> تتبع الاختصارات عند نقل الملفات بين الأجهزة. >> Tracks shortcuts when files move between drives.
svc: WpcMonSvc >> optional >> الرقابة الأبوية (Family Safety). أوقفها إن لم تستخدمها. >> Parental controls (Family Safety). Disable if unused.
svc: icssvc >> optional >> نقطة الاتصال المحمولة (Hotspot). >> Mobile hotspot.
svc: XboxGipSvc >> optional >> ملحقات Xbox (يد التحكم) — اتركها إن كنت تستخدم يد Xbox. >> Xbox accessories — keep it if you use an Xbox controller.
svc: CscService >> optional >> الملفات غير المتصلة لشبكات الشركات. >> Offline files for company networks.
svc: iphlpsvc >> optional >> دعم IPv6 وتقنيات الأنفاق؛ يحتاجها بعض برامج الـ VPN والألعاب. >> IPv6 and tunnelling; some VPNs and games need it.
svc: WFDSConMgrSvc >> optional >> عرض الشاشة لاسلكياً (Miracast). >> Wireless display (Miracast).
svc: RasMan, SstpSvc, PolicyAgent >> optional >> اتصالات VPN المدمجة في ويندوز. >> Built-in Windows VPN connections.
svc: vmms, vmcompute, HvHost >> optional >> Hyper-V والأجهزة الافتراضية. >> Hyper-V and virtual machines.
svc: ssh-agent >> optional >> أداة SSH للمطورين. >> SSH agent for developers.
svc: edgeupdate, edgeupdatem, gupdate, gupdatem, GoogleUpdaterService, GoogleUpdaterInternalService, MozillaMaintenance, brave, bravem >> optional >> تحديث المتصفح؛ يُفضّل إبقاؤه (يدوي) لأن تحديثات المتصفح أمنية. >> Browser updater; best kept on Manual since browser updates are security fixes.
svc: Steam Client Service >> optional >> تحتاجها Steam لتثبيت وتحديث الألعاب؛ تعمل يدوياً عند الحاجة فقط. >> Steam needs it to install and update games; runs only when needed.
svc: jhi_service, LMS, WMIRegistrationService >> optional >> Intel Management Engine — نادراً ما يحتاجها المستخدم المنزلي. >> Intel Management Engine — rarely needed by home users.
svc: RtkAudioUniversalService >> optional >> خدمة لوحة تحكم صوت Realtek. >> Realtek audio control panel service.

# ===================== Windows telemetry tasks =====================
task: \Microsoft\Windows\Customer Experience Improvement Program\Consolidator >> disable >> برنامج تحسين تجربة العملاء: يجمع ويرسل إحصاءات الاستخدام. >> Customer Experience Improvement Program: collects and sends usage stats.
task: \Microsoft\Windows\Customer Experience Improvement Program\UsbCeip >> disable >> يجمع إحصاءات استخدام USB ويرسلها. >> Collects and sends USB usage stats.
task: \Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser >> disable >> يفحص البرامج ويرسل بيانات التوافق؛ يسبب استهلاك قرص ومعالج. >> Scans programs and sends compatibility data; causes disk and CPU load.
task: \Microsoft\Windows\Application Experience\ProgramDataUpdater >> disable >> يجمع بيانات البرامج ضمن برنامج تحسين التجربة. >> Collects program data for the improvement program.
task: \Microsoft\Windows\Autochk\Proxy >> disable >> يجمع بيانات SQM ويرسلها. >> Collects and sends SQM data.
task: \Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector >> disable >> يرسل بيانات تشخيص القرص. >> Sends disk diagnostic data.
task: \Microsoft\Windows\Feedback\Siuf\DmClient >> disable >> يرسل بيانات الملاحظات (Feedback). >> Sends feedback data.
task: \Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload >> disable >> يرسل بيانات الملاحظات (Feedback). >> Sends feedback data.
task: \Microsoft\Windows\Windows Error Reporting\QueueReporting >> optional >> إرسال تقارير الأخطاء المتراكمة. >> Sends queued error reports.
task: \Microsoft\Windows\Maps\MapsUpdateTask >> optional >> تحديث الخرائط دون اتصال. >> Updates offline maps.

# ===================== patterns =====================
pat: avast|\bavg\b|kaspersky|\bavp\.exe|\beset\b|ekrn|egui\.exe|bitdefender|\bbdagent|norton|symantec|mcafee|malwarebytes|\bmbam|sophos|trend ?micro|webroot|f-secure|comodo|360 ?total|zonealarm|windows defender|SecurityHealth|MsMpEng >> critical >> برنامج حماية/مكافحة فيروسات. لا توقفه إلا إذا كنت ستستبدله ببرنامج حماية آخر. >> Security / antivirus software. Only stop it if you are replacing it with another one.
pat: ctfmon >> critical >> مسؤول عن لوحة المفاتيح وتبديل اللغة (عربي/إنجليزي). >> Handles the keyboard and language switching.
pat: synaptics|SynTP|ETDCtrl|\belan\b|Apoint|PrecisionTouchpad >> critical >> تعريف لوحة اللمس (التاتش باد)؛ إيقافه قد يعطّل الإيماءات والتمرير. >> Touchpad driver; stopping it may break gestures and scrolling.
pat: IAStor|RstMwService|Rapid Storage >> critical >> تعريف التخزين من Intel (RST). >> Intel storage driver (RST).
pat: NvTmRep|NvTelemetry|telemetry|\bCEIP\b >> disable >> جمع إحصاءات استخدام (Telemetry) لا تفيدك وتستهلك موارد. >> Usage statistics collection (telemetry) that does nothing for you.
pat: Default Browser Agent >> disable >> وكيل Firefox لجمع بيانات المتصفح الافتراضي؛ لا يفيدك. >> Firefox agent that reports default-browser data; useless to you.
pat: MicrosoftEdgeAutoLaunch|msedge\.exe.*--no-startup-window >> disable >> يشغّل Edge مخفياً مع الإقلاع ليبدو أسرع؛ يستهلك ذاكرة بلا داعٍ. >> Starts Edge hidden at boot to look faster; wastes memory.
pat: \bSteam|EpicGames|\bOrigin\b|EADesktop|\bEA app\b|Battle\.net|Ubisoft|\buplay|GOG Galaxy|GalaxyClient|RiotClient|Rockstar|Overwolf|Wallpaper ?Engine|\bMedal\b >> disable >> منصة ألعاب/ترفيه؛ لا حاجة لتشغيلها مع الإقلاع. افتحها عندما تريد اللعب. >> Gaming / entertainment platform; no need to start it at boot. Open it when you want to play.
pat: Spotify|Discord|\bSkype|\bTeams\b|ms-teams|MSTeams|\bZoom\b|WhatsApp|Telegram|Viber|Messenger|\bSlack\b|\bSignal\b >> disable >> برنامج تواصل/ترفيه يبطئ الإقلاع ويستهلك الذاكرة. عطّله إلا إذا كنت تحتاج إشعاراته فور تشغيل الجهاز. >> Chat / entertainment app that slows boot and uses memory. Disable unless you need its notifications right after boot.
pat: uTorrent|BitTorrent|qbittorrent|Free Download Manager|\bIDMan\b >> disable >> برنامج تحميل يعمل في الخلفية ويستهلك الشبكة. افتحه يدوياً عند الحاجة. >> Download manager running in the background and using bandwidth. Open it manually.
pat: AdobeARM|Acrobat.*Update|AdobeGCClient|CCXProcess|Creative Cloud|AdobeCollabSync >> disable >> خدمات Adobe الخلفية (تحديث/مزامنة)؛ تستهلك موارد دائماً والبرامج تعمل بدونها. >> Adobe background helpers (update / sync); always using resources and apps work without them.
pat: iTunesHelper|\bjusched|Java.*Update|CCleaner|Opera.*(assistant|autoupdate)|Cortana|Grammarly|Lightshot >> disable >> برنامج مساعد يعمل مع الإقلاع بلا ضرورة. >> Helper that starts at boot for no real reason.
pat: TeamViewer|AnyDesk|RustDesk|Splashtop >> disable >> برنامج تحكم عن بُعد. تشغيله الدائم خطر أمني؛ شغّله فقط عند الحاجة. >> Remote-control software. Keeping it always on is a security risk; run it only when needed.
pat: OneDrive|Dropbox|GoogleDrive|Google Drive|iCloud|MEGAsync|pCloud >> optional >> مزامنة الملفات السحابية. إن كنت تعتمد عليه للنسخ الاحتياطي التلقائي اتركه مفعّلاً. >> Cloud file sync. Keep it if you rely on it for automatic backup.
pat: RtkAud|Realtek|Waves|MaxxAudio|Dolby|Nahimic|SonicStudio|\bDTS\b >> optional >> لوحة تحكم/تحسينات الصوت. إن كنت تستخدم مؤثرات الصوت أو سماعات خاصة اتركه. >> Audio control panel / enhancements. Keep it if you use sound effects or special headphones.
pat: NVIDIA|nvcontainer|NvBackend|NVDisplay|RadeonSoftware|\bAMD\b|igfx|IntelGraphics|igcc >> optional >> أدوات كرت الشاشة (لوحة التحكم، التسجيل، تحديث التعريف). لوحة التحكم مفيدة، والإضافات يمكن إيقافها. >> Graphics card tools (control panel, recording, driver updates). The control panel is useful; extras can go.
pat: Razer|lghub|Logitech|iCUE|Corsair|SteelSeries|HyperX|Armoury|\bROG\b|MSI ?Center|Dragon Center|Lenovo|\bHP ?(Support|Audio|Smart)|\bDell\b|Alienware >> optional >> برنامج إدارة الجهاز أو الملحقات (إضاءة، أزرار، مراوح، بطارية). إن كنت تستخدم مزاياه اتركه. >> Device / peripheral software (lighting, buttons, fans, battery). Keep it if you use its features.
pat: VMware|VirtualBox|\bVBox|Docker >> optional >> أدوات الأجهزة الافتراضية؛ اجعلها يدوية إن لم تستخدمها يومياً. >> Virtual machine tools; set to Manual if you do not use them daily.
pat: NordVPN|ExpressVPN|ProtonVPN|Surfshark|OpenVPN|WireGuard|Cloudflare WARP|Windscribe >> optional >> برنامج VPN؛ إن كنت تريد الحماية فور الإقلاع اتركه. >> VPN; keep it if you want protection right from boot.
pat: KeePass|Bitwarden|1Password|LastPass|Dashlane >> optional >> مدير كلمات مرور. >> Password manager.
pat: update|updater|maintenance >> optional >> خدمة/مهمة تحديث. إيقافها يوفّر موارد لكن البرنامج لن يتحدث تلقائياً — لا توقف تحديث المتصفحات وبرامج الحماية. >> Updater. Disabling saves resources but the app will not update itself — do not disable browser or antivirus updaters.
'@


$script:SvcRules  = @{}
$script:TaskRules = @{}
$script:PatRules  = New-Object System.Collections.Generic.List[object]

# -Custom: قواعد المستخدم لها الأولوية، لكنها لا تستطيع خفض تصنيف عنصر مهم (حماية من ملف قواعد مُعدَّل)
# -Custom: user rules win, but they can never downgrade a built-in "critical" item (protects against a tampered rules file)
function Import-Rules([string]$Text, [switch]$Custom) {
    $insertAt = 0
    foreach ($line in ($Text -split "`r?`n")) {
        $l = $line.Trim()
        if (-not $l -or $l.StartsWith('#')) { continue }
        $parts = $l -split '\s*>>\s*', 4
        if ($parts.Count -lt 3) { continue }
        $cat = $parts[1].Trim().ToLowerInvariant()
        if (-not $script:CatOrder.ContainsKey($cat)) { continue }
        $ar = $parts[2].Trim()
        $en = if ($parts.Count -ge 4 -and $parts[3].Trim()) { $parts[3].Trim() } else { $ar }
        $i = $parts[0].IndexOf(':')
        if ($i -lt 1) { continue }
        $kind = $parts[0].Substring(0, $i).Trim().ToLowerInvariant()
        $key  = $parts[0].Substring($i + 1).Trim()
        $rule = @{ Cat = $cat; ar = $ar; en = $en; Custom = [bool]$Custom }
        switch ($kind) {
            'svc' {
                foreach ($k in $key.Split(',')) {
                    $k = $k.Trim().ToLowerInvariant(); if (-not $k) { continue }
                    $old = $script:SvcRules[$k]
                    if ($Custom -and $old -and $old.Cat -eq 'critical' -and $cat -ne 'critical') { continue }
                    $script:SvcRules[$k] = $rule
                }
            }
            'task' {
                $k = $key.ToLowerInvariant(); $old = $script:TaskRules[$k]
                if ($Custom -and $old -and $old.Cat -eq 'critical' -and $cat -ne 'critical') { continue }
                $script:TaskRules[$k] = $rule
            }
            'pat' {
                try {
                    # حد زمني يمنع تعليق البرنامج بسبب تعبير نمطي سيئ / timeout guards against a catastrophic regex
                    $rule.Regex = New-Object System.Text.RegularExpressions.Regex($key, 'IgnoreCase', [TimeSpan]::FromMilliseconds(250))
                    if ($Custom) { $script:PatRules.Insert($insertAt, $rule); $insertAt++ } else { $script:PatRules.Add($rule) }
                } catch { }
            }
        }
    }
}

function Initialize-Rules {
    $script:SvcRules.Clear(); $script:TaskRules.Clear(); $script:PatRules.Clear()
    Import-Rules $script:BuiltinRules
    $custom = Join-Path $script:AppDir 'rules-custom.txt'
    if (Test-Path -LiteralPath $custom -PathType Leaf) {
        try { if ((Get-Item -LiteralPath $custom).Length -le 1MB) { Import-Rules ([IO.File]::ReadAllText($custom, [Text.Encoding]::UTF8)) -Custom } } catch { }
    }
}

# ======================================================================
#  أدوات مساعدة / Helpers
# ======================================================================
function Set-Status([string]$Text, [double]$Progress = -1) {
    if ($script:statusText) {
        $script:statusText.Text = $Text
        if ($script:scanOverlay -and $script:scanOverlay.Visibility -eq 'Visible') {
            $script:scanText.Text = $Text
            if ($Progress -ge 0) { $script:scanProgress.Value = $Progress }
        }
        $script:window.Dispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::Background)
    } elseif ($ScanOnly) { Write-Host $Text }
}

# رسالة بنفس مظهر البرنامج / a message in the app's own theme
function Show-Msg([string]$Text, [string]$Icon = 'Information', [string]$Buttons = 'OK') {
    $owner = if ($script:ActiveDialog) { $script:ActiveDialog } else { $script:window }
    if (-not $owner -or -not $owner.IsVisible) { return "$([Windows.MessageBox]::Show($Text, $script:AppName, $Buttons, $Icon))" }
    $dlg = New-XamlWindow $script:MsgXaml
    $dlg.Owner = $owner
    $ask = ($Buttons -eq 'YesNo')
    $g, $bg, $fg = switch ($Icon) {
        'Warning'  { 0xE7BA, 'WarnBg', 'WarnFg' }
        'Error'    { 0xEA39, 'SuspBg', 'SuspFg' }
        'Question' { 0xE897, 'AccentSoft', 'AccentText' }
        default    { 0xE946, 'AccentSoft', 'AccentText' }
    }
    $dlg.FindName('mTile').Background = $script:C[$bg]
    $i = $dlg.FindName('mIcon'); $i.Text = [string][char]$g; $i.Foreground = $script:C[$fg]
    $dlg.FindName('mText').Text = $Text
    $yes = $dlg.FindName('mYes'); $no = $dlg.FindName('mNo')
    $yes.Content = if ($ask) { T 'yes' } else { T 'ok' }; $no.Content = T 'no'
    $script:MsgResult = if ($ask) { 'No' } else { 'OK' }
    if ($ask) {
        $no.IsCancel = $true
        # في التحذيرات الزر الافتراضي هو «لا» / for warnings the default button is "No"
        if ($Icon -eq 'Warning') { $yes.Style = $dlg.FindResource('BtnDanger'); $no.IsDefault = $true } else { $yes.IsDefault = $true }
        $no.Add_Click({ $script:MsgDlg.Close() })
    } else { $no.Visibility = 'Collapsed'; $yes.IsDefault = $true; $yes.IsCancel = $true }
    $yes.Add_Click({ if ($script:MsgResult -eq 'No') { $script:MsgResult = 'Yes' }; $script:MsgDlg.Close() })
    Set-DialogScale $dlg
    $script:MsgDlg = $dlg
    [void]$dlg.ShowDialog()
    return $script:MsgResult
}

function Get-ExePath([string]$Cmd) {
    if ([string]::IsNullOrWhiteSpace($Cmd)) { return '' }
    $c = [Environment]::ExpandEnvironmentVariables($Cmd.Trim())
    $p = $null
    if ($c.StartsWith('"')) { $e = $c.IndexOf('"', 1); if ($e -gt 1) { $p = $c.Substring(1, $e - 1) } }
    if (-not $p) {
        $m = [regex]::Match($c, '^(.+?\.(exe|com|bat|cmd|vbs|js|ps1|lnk|scr|msc))(?=\s|,|$)', 'IgnoreCase')
        if ($m.Success) { $p = $m.Groups[1].Value } else { $p = ($c -split '\s+')[0] }
    }
    if ($p.StartsWith('\??\')) { $p = $p.Substring(4) }
    if ($p -match '^\\SystemRoot\\') { $p = $env:SystemRoot + $p.Substring(11) }
    if ($p -match '^(system32|syswow64)\\') { $p = Join-Path $env:SystemRoot $p }
    if ($p -and -not [IO.Path]::IsPathRooted($p) -and $p.IndexOfAny([char[]]'*?[]"<>|') -lt 0) {
        $w = Get-Command -Name $p -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($w) { $p = $w.Source }
    }
    return $p
}


# ملفات هذا الجهاز فقط: لا نلمس مسارات الشبكة (\\server) ولا أقراص الشبكة، حتى لا يتصل الجهاز بخادم خارجي
# (فتح مسار شبكة يرسل بيانات تسجيل دخولك تلقائياً لذلك الخادم)
# Files on this PC only: network paths (\\server) and network drives are never touched, so the PC never
# connects to an outside server (opening one would automatically send your Windows sign-in data to it)
$script:DriveTypes = @{}
function Get-DriveKind([string]$Path) {
    if (-not $Path -or $Path -notmatch '^[A-Za-z]:\\') { return '' }
    $d = $Path.Substring(0, 3).ToUpperInvariant()
    if (-not $script:DriveTypes.ContainsKey($d)) {
        $t = 'Unknown'; try { $t = "$((New-Object IO.DriveInfo $d).DriveType)" } catch { }
        $script:DriveTypes[$d] = $t
    }
    return $script:DriveTypes[$d]
}
function Test-LocalPath([string]$Path) {
    if (-not $Path -or $Path.Contains('"')) { return $false }
    return ((Get-DriveKind $Path) -in 'Fixed', 'Removable', 'CDRom', 'Ram')
}
function Test-NetworkPath([string]$Path) {
    if (-not $Path) { return $false }
    if ($Path -match '^\\\\' -and $Path -notmatch '^\\\\[?.]\\') { return $true }
    return ((Get-DriveKind $Path) -eq 'Network')
}

# أيقونة البرنامج الحقيقية من ملفه، تُقرأ محلياً ولا تُرسل لأي مكان / the program's real icon, read locally and never sent anywhere
$script:IconCache = @{}
function Get-AppIcon([string]$Path) {
    if (-not (Test-LocalPath $Path)) { return $null }
    $k = $Path.ToLowerInvariant()
    if ($script:IconCache.ContainsKey($k)) { return $script:IconCache[$k] }
    $src = $null
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        try {
            $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($Path)
            if ($ico) {
                try {
                    $src = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($ico.Handle, [Windows.Int32Rect]::Empty, [Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
                    $src.Freeze()
                } finally { $ico.Dispose() }
            }
        } catch { $src = $null }
    }
    $script:IconCache[$k] = $src
    return $src
}

$script:FileCache = @{}
function Get-FileInfoCached([string]$Path, [switch]$CheckSignature) {
    $key = ("$Path").ToLowerInvariant()
    $r = $script:FileCache[$key]
    if (-not $r) {
        $r = [pscustomobject]@{ Exists = $false; Company = ''; Desc = ''; Sig = ''; Signer = ''; SigOk = $false; SigChecked = $false }
        if ((Test-LocalPath $Path) -and (Test-Path -LiteralPath $Path -PathType Leaf)) {
            $r.Exists = $true
            try { $vi = [Diagnostics.FileVersionInfo]::GetVersionInfo($Path); $r.Company = "$($vi.CompanyName)".Trim(); $r.Desc = "$($vi.FileDescription)".Trim() } catch { }
        }
        $script:FileCache[$key] = $r
    }
    if ($CheckSignature -and $r.Exists -and -not $r.SigChecked) {
        $r.SigChecked = $true
        try {
            $s = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
            switch ("$($s.Status)") {
                'Valid'     { $r.SigOk = $true; $r.Sig = T 'sig_ok' }
                'NotSigned' { $r.Sig = T 'sig_none' }
                default     { $r.Sig = (T 'sig_bad') -f $s.Status }
            }
            if ($s.SignerCertificate) {
                $r.Signer = ($s.SignerCertificate.Subject -replace '^CN="?([^",]+).*$', '$1')
                if ($r.SigOk) { $r.Sig = "$(T 'sig_ok') ($($r.Signer))" }
            }
        } catch { $r.Sig = T 'sig_err' }
    }
    return $r
}

function Test-WindowsFile([string]$Path, $Fi) {
    if (-not $Path) { return $false }
    if ($Path -notlike "$env:SystemRoot\*") { return $false }
    if ($Path -match '\\DriverStore\\') { return $false }
    if ($Fi -and $Fi.Company -and $Fi.Company -notmatch 'Microsoft') { return $false }
    return $true
}

function Set-Category($It, [string]$Cat, [string]$Reason) {
    $It.CatKey = $Cat; $It.CatText = $script:CatText[$Cat]; $It.SortOrder = $script:CatOrder[$Cat]; $It.Reason = $Reason
}

function Test-Suspicious($It, $Fi) {
    $p = "$($It.Path)"; $c = "$($It.CommandLine)"
    if (Test-NetworkPath $p) { return T 'r_network' }
    if ($p -match '\\(Temp|Tmp)\\') { return T 'r_temp' }
    if ($p -match '\\Users\\Public\\|\\Downloads\\|\$Recycle\.Bin') { return T 'r_odd' }
    if ($c -match '(-enc(odedcommand)?\s|-w(indowstyle)?\s+h(idden)?\b|frombase64string|downloadstring|invoke-webrequest|\biex\b|mshta(\.exe)?\s+["'']?(https?|javascript|vbscript)|regsvr32.+/i:https?)') { return T 'r_hidden' }
    if ($Fi -and $Fi.Exists -and $Fi.SigChecked -and -not $Fi.SigOk -and $p -match '\\AppData\\' -and $p -match '\.(exe|scr|com)$' -and -not $Fi.Company) { return T 'r_unsigned' }
    return $null
}


function Resolve-Category($It, $Fi) {
    $L = $script:LangKey
    if ($It.Kind -eq 'service') {
        $r = $script:SvcRules[($It.Name -replace '_[0-9a-f]{4,}$', '').ToLowerInvariant()]
        if ($r) { Set-Category $It $r.Cat $r[$L]; return }
    } elseif ($It.Kind -eq 'task') {
        $r = $script:TaskRules[$It.Name.ToLowerInvariant()]
        if ($r) { Set-Category $It $r.Cat $r[$L]; return }
    }
    if ($It.Kind -ne 'service' -or -not $It.IsWindows) {
        $s = Test-Suspicious $It $Fi
        if ($s) { Set-Category $It 'suspicious' $s; return }
    }
    if (-not $It.IsWindows -and (Test-LocalPath $It.Path) -and $Fi -and -not $Fi.Exists -and $It.Path -notmatch '\.lnk$') {
        Set-Category $It 'disable' (T 'r_missing'); return
    }
    if ($It.Kind -ne 'service' -or -not $It.IsWindows) {
        $hay = "$($It.Name) | $($It.DisplayName) | $($It.Path) | $($It.CommandLine) | $($It.Publisher)"
        foreach ($p in $script:PatRules) {
            $hit = $false; try { $hit = $p.Regex.IsMatch($hay) } catch { }   # timeout protects against bad custom regex
            if (-not $hit) { continue }
            if ($p.Custom -and $p.Cat -ne 'critical') {
                # قاعدة مخصّصة لا تُلغي حماية برنامج أمان أو تعريف مهم / a custom rule never unprotects a built-in critical match
                foreach ($q in $script:PatRules) {
                    if ($q.Custom -or $q.Cat -ne 'critical') { continue }
                    $h2 = $false; try { $h2 = $q.Regex.IsMatch($hay) } catch { }
                    if ($h2) { Set-Category $It $q.Cat $q[$L]; return }
                }
            }
            Set-Category $It $p.Cat $p[$L]; return
        }
    }
    switch ($It.Kind) {
        'service' {
            if ($It.IsWindows) {
                if ($It.RawStartMode -like '*Auto') { Set-Category $It 'neutral' (T 'r_win_auto') } else { Set-Category $It 'neutral' (T 'r_win_manual') }
            } elseif ($It.RawStartMode -eq 'Disabled') { Set-Category $It 'neutral' (T 'r_3p_disabled') }
            elseif ($It.RawStartMode -in @('Manual', 'Unknown')) { Set-Category $It 'neutral' (T 'r_3p_manual') }
            else { Set-Category $It 'optional' ((T 'r_3p_auto') -f $It.Publisher) }
        }
        'startup' { Set-Category $It 'optional' (T 'r_startup') }
        'task' { if ($It.IsWindows) { Set-Category $It 'neutral' (T 'r_task_win') } else { Set-Category $It 'optional' (T 'r_task_3p') } }
    }
}

function Format-Mem([double]$Mb) { if ($Mb -ge 1) { return ('{0:N0} MB' -f $Mb) } return '' }

function Set-ServiceState($It, $S) {
    $raw = "$($S.StartMode)"
    if ($raw -eq 'Auto' -and $S.DelayedAutoStart) { $raw = 'DelayedAuto' }
    if (-not $raw) { $raw = 'Unknown' }
    $It.RawStartMode = $raw
    $It.StartMode = T "sm_$raw"
    $It.RawStatus = "$($S.State)"
    $st = $script:Str["st_$($S.State)"]; if (-not $st) { $st = T 'st_other' }
    $It.Status = $st
    $It.Active = ($raw -ne 'Disabled')
}

function Set-StartupState($It, [bool]$En) {
    $It.Active = $En; $It.RawStartMode = if ($En) { 'Enabled' } else { 'Disabled' }
    $It.StartMode = if ($En) { T 'su_enabled' } else { T 'su_disabled' }
}

# ======================================================================
#  تطبيقات متجر مايكروسوفت التي تبدأ مع ويندوز / Microsoft Store apps that start with Windows
# ======================================================================
function Get-StoreText($Pkg, [string]$S) {
    if ($S -notlike 'ms-resource:*') { return $S }
    $r = $S.Substring(12)
    $tries = if ($r.StartsWith('//')) { @("ms-resource:$r") } else { @("ms-resource://$($Pkg.Name)/resources/$r", "ms-resource://$($Pkg.Name)/$r") }
    foreach ($t in $tries) { $v = [BlNative]::LoadText('@{' + $Pkg.PackageFullName + '?' + $t + '}'); if ($v) { return $v } }
    return ''
}
function Get-StoreIcon([string]$Dir, [string]$Rel) {
    if (-not $Rel -or $Rel.Contains('..') -or -not (Test-LocalPath $Dir)) { return $null }
    try {
        $full = Join-Path $Dir $Rel; $base = [IO.Path]::GetFileNameWithoutExtension($full)
        $f = Get-ChildItem -LiteralPath (Split-Path $full) -File -ErrorAction Stop |
            Where-Object { $_.Extension -eq '.png' -and ($_.BaseName -eq $base -or $_.BaseName.StartsWith("$base.")) -and $_.Name -notmatch 'contrast|lightunplated' } |
            Sort-Object { if ($_.Name -match 'targetsize-(48|44|64)') { 0 } elseif ($_.Name -match 'scale-200') { 1 } elseif ($_.Name -match 'targetsize-(32|256)') { 2 } else { 3 } } | Select-Object -First 1
        if (-not $f) { return $null }
        $b = New-Object Windows.Media.Imaging.BitmapImage
        $b.BeginInit(); $b.CacheOption = 'OnLoad'; $b.DecodePixelWidth = 40; $b.UriSource = New-Object Uri $f.FullName; $b.EndInit(); $b.Freeze()
        return $b
    } catch { return $null }
}
function Get-StoreItems($Procs) {
    $list = New-Object System.Collections.Generic.List[BlItem]
    if (-not (Test-Path -LiteralPath $script:StoreRoot)) { return , $list }
    $pk = @{}; try { foreach ($p in @(Get-AppxPackage -ErrorAction Stop)) { $pk["$($p.PackageFamilyName)"] = $p } } catch { }
    foreach ($fam in @(Get-ChildItem -LiteralPath $script:StoreRoot -ErrorAction SilentlyContinue)) {
        $pkg = $pk["$($fam.PSChildName)"]; if (-not $pkg) { continue }
        $man = $null
        foreach ($tk in @(Get-ChildItem -LiteralPath $fam.PSPath -ErrorAction SilentlyContinue)) {
            $state = $tk.GetValue('State'); if ($state -isnot [int]) { continue }
            $key = "$($script:StoreRoot)\$($fam.PSChildName)\$($tk.PSChildName)"
            if (-not (Test-StoreKey $key)) { continue }
            if (-not $man) { try { $man = [xml][IO.File]::ReadAllText((Join-Path $pkg.InstallLocation 'AppxManifest.xml')) } catch { break } }
            $app = $null; $ext = $null
            foreach ($a in @($man.GetElementsByTagName('Application'))) {
                foreach ($x in @($a.GetElementsByTagName('*'))) { if ($x.LocalName -eq 'StartupTask' -and $x.GetAttribute('TaskId') -eq $tk.PSChildName) { $app = $a; $ext = $x } }
            }
            if (-not $app) { continue }   # بقايا مفتاح قديم / a leftover key
            $ve = @($app.GetElementsByTagName('*') | Where-Object { $_.LocalName -eq 'VisualElements' })[0]
            $exe = "$($ext.ParentNode.GetAttribute('Executable'))"; if (-not $exe) { $exe = "$($app.GetAttribute('Executable'))" }
            $it = New-Object BlItem
            $it.Kind = 'startup'; $it.KindText = T 'k_store'; $it.Name = "$($fam.PSChildName)!$($tk.PSChildName)"
            $it.ApprovedKey = $key; $it.ValueName = 'State'; $it.Location = T 'loc_store'
            $it.DisplayName = Get-StoreText $pkg "$($ve.GetAttribute('DisplayName'))"
            if (-not $it.DisplayName) { $it.DisplayName = Get-StoreText $pkg "$($man.Package.Properties.DisplayName)" }
            if (-not $it.DisplayName) { $it.DisplayName = $pkg.Name }
            $it.Description = Get-StoreText $pkg "$($ve.GetAttribute('Description'))"
            $it.Publisher = Get-StoreText $pkg "$($man.Package.Properties.PublisherDisplayName)"; if (-not $it.Publisher) { $it.Publisher = T 'unknown' }
            $it.Signature = if ("$($pkg.SignatureKind)" -eq 'Store') { T 'sig_store' } elseif ("$($pkg.SignatureKind)" -eq 'None') { T 'sig_none' } else { T 'sig_ok' }
            $it.Path = if ($exe) { Join-Path $pkg.InstallLocation $exe } else { '' }
            $it.CommandLine = if ($it.Path) { '"{0}"' -f $it.Path } else { $it.Name }
            Set-StartupState $it ($state -in 2, 4)
            $dir = "$($pkg.InstallLocation)".TrimEnd('\') + '\'
            $mem = 0.0; foreach ($p in $Procs) { if ("$($p.ExecutablePath)".StartsWith($dir, [StringComparison]::OrdinalIgnoreCase)) { $mem += [double]$p.WorkingSetSize / 1MB } }
            Set-RunState $it $mem
            $it.Icon = Get-StoreIcon $pkg.InstallLocation "$($ve.GetAttribute('Square44x44Logo'))"
            Resolve-Category $it ([pscustomobject]@{ Exists = $true; SigChecked = $true; SigOk = $true; Company = $it.Publisher })
            $list.Add($it)
        }
    }
    return , $list
}

# ======================================================================
#  الفحص / Scan
# ======================================================================
function Set-RunState($It, [double]$Mem) {
    $It.MemoryMB = $Mem; $It.MemoryText = Format-Mem $Mem
    $It.RawStatus = if ($Mem -gt 0) { 'Running' } else { 'Stopped' }
    $It.Status = if ($Mem -gt 0) { T 'su_running' } else { T 'su_notrunning' }
}
# ذاكرة البرنامج نفسه: المشغّلات العامة (PowerShell, cmd...) تُطابق بأمرها كاملاً حتى لا تُنسب لها عمليات أخرى
# The program's own memory: shared hosts (PowerShell, cmd...) must match by their arguments, so other windows are not counted
function Find-ItemProcs([string]$Path, [string]$Cmd, $Procs) {
    if (-not $Path) { return }
    $exe = "$Path".Substring("$Path".LastIndexOf('\') + 1)
    if ($exe -eq 'Update.exe' -and $Cmd -match '--processStart(?:AndWait)?[ =]+"?([^"\s]+\.exe)') {
        $name = $Matches[1]; $dir = $Path.Substring(0, $Path.LastIndexOf('\') + 1)
        foreach ($p in $Procs) { if ($p.Name -eq $name -and "$($p.ExecutablePath)".StartsWith($dir, [StringComparison]::OrdinalIgnoreCase)) { $p } }
        return
    }
    if ($exe -match $script:HostExe) {
        $a = if ($Cmd -match '^\s*(?:"[^"]+"|\S+)\s+(.{4,})$') { $Matches[1].Trim() } else { '' }
        if ($a) { foreach ($p in $Procs) { if ($p.Name -eq $exe -and "$($p.CommandLine)".IndexOf($a, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $p } } }
        return
    }
    # بعض البرامج تخفي مسارها عن الحسابات العادية، فيكفي الاسم / some programs hide their path from normal accounts, then the name is enough
    foreach ($p in $Procs) { if ("$($p.ExecutablePath)" -eq $Path -or (-not $p.ExecutablePath -and $p.Name -eq $exe)) { $p } }
}
$script:HostExe = '^(powershell|pwsh|cmd|wscript|cscript|mshta|rundll32|regsvr32|explorer|conhost|python|pythonw|java|javaw|node|msiexec)\.exe$'
function Get-ItemMemory([string]$Path, [string]$Cmd, $Procs, $ByPath) {
    if (-not $Path) { return 0.0 }
    $exe = "$Path".Substring("$Path".LastIndexOf('\') + 1)
    if ($exe -ne 'Update.exe' -and $exe -notmatch $script:HostExe) { return [double]$ByPath[$Path.ToLowerInvariant()] }
    $sum = 0.0; foreach ($p in (Find-ItemProcs $Path $Cmd $Procs)) { $sum += [double]$p.WorkingSetSize / 1MB }
    return $sum
}

# ======================================================================
#  تأثير كل برنامج على الإقلاع / Startup impact of each program
#  المصدر: قياس مِنظار نفسه لآخر إقلاع، أو قياسات ويندوز (نفس مصدر «مدير المهام») إذا كانت حديثة
#  Source: BootLens' own measurement of the last boot, or Windows' (the one Task Manager uses) when it is recent
# ======================================================================
function Get-ImpactData {
    $j = Read-JsonFile $script:ImpactFile; $boots = @(@($j.boots) | Where-Object { $_ -and $_.procs })
    if ($boots.Count) {
        return @($boots | ForEach-Object { [pscustomobject]@{ When = "$($_.t)".Replace('T', ' ').Substring(0, 16); Ready = [double]$_.ready; HasDelay = $true
            Procs = @($_.procs | ForEach-Object { [pscustomobject]@{ Name = "$($_.n)"; ExecutablePath = "$($_.p)"; CommandLine = "$($_.c)"; Id = [int]$_.id; Parent = [int]$_.pp; Cpu = [double]$_.cpu; Io = [double]$_.io; Sec = [double]$_.s } }) } })
    }
    if (-not $script:IsAdmin) { return @() }
    try {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $f = Get-ChildItem -LiteralPath (Join-Path ([Environment]::GetFolderPath('System')) 'wdi\LogFiles\StartupInfo') -Filter "$($sid)_StartupInfo*.xml" -ErrorAction Stop | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $f -or $f.LastWriteTime -lt (Get-Date).AddDays(-60) -or $f.Length -gt 5MB) { return @() }   # قديم: ويندوز لم يقس منذ مدة / stale: Windows has not measured for a while
        $x = New-Object Xml.XmlDocument; $x.XmlResolver = $null; $x.Load($f.FullName)
        return @([pscustomobject]@{ When = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm'); Ready = 0.0; HasDelay = $false   # ويندوز يعطي الاستهلاك فقط / Windows only tells the usage
            Procs = @($x.SelectNodes('/StartupData/Process') | ForEach-Object {
                $n = $_.GetAttribute('Name')
                [pscustomobject]@{ Name = $n.Substring($n.LastIndexOf('\') + 1); ExecutablePath = $n; CommandLine = "$($_.SelectSingleNode('CommandLine').InnerText)"; Id = [int]$_.GetAttribute('PID'); Parent = [int]"$($_.SelectSingleNode('ParentPID').InnerText)"; Sec = 0.0
                    Cpu = [double]"$($_.SelectSingleNode('CpuUsage').InnerText)" / 1e6; Io = [double]"$($_.SelectSingleNode('DiskUsage').InnerText)" / 1MB }
            }) })
    } catch { return @() }
}
function Format-Delay([double]$S) { if ($S -lt 0.1) { return (T 'dly_tiny') } return (T 'dly') -f $S.ToString('0.0', [Globalization.CultureInfo]::InvariantCulture) }
function Set-ItemImpact($It, [double]$Cpu, [double]$Io, [double]$Delay = -1, [int]$Boots = 0) {
    $It.Delay = $Delay
    # بالثواني إذا قسناها، وإلا بالاستهلاك (كل 100 ميجابايت كثانية) / in seconds when measured, otherwise by usage (every 100 MB counts as one second)
    $It.ImpactScore = if ($Delay -ge 0) { $Delay } else { $Cpu + $Io / 100 }
    $hi, $mid = if ($Delay -ge 0) { 3, 1 } else { 2, 0.5 }
    $It.ImpactKey = if ($It.ImpactScore -ge $hi) { 'high' } elseif ($It.ImpactScore -ge $mid) { 'medium' } else { 'low' }
    $It.ImpactText = T "imp_$($It.ImpactKey)"
    $It.ImpactDetail = (T 'imp_detail') -f $Cpu.ToString('0.0', [Globalization.CultureInfo]::InvariantCulture), [Math]::Round($Io)
    $It.DelayText = if ($Delay -ge 0) { Format-Delay $Delay } else { $It.ImpactText }
    $It.ImpactTip = if ($Delay -ge 0) { (T 'dly_tip') -f $It.DelayText, $It.ImpactText, $It.ImpactDetail, $Boots } else { $It.ImpactDetail }
}
# كم نوفّر إذا أوقفنا هذه العناصر؟ (البرنامج الواحد يُحسب مرة) / what would turning these off save? (each program is counted once)
function Get-Savings($Items) {
    $seen = @{}; $sum = 0.0
    foreach ($it in $Items) { if ($it.Active -and $it.Delay -gt 0) { $k = "$($it.Path)|$($it.CommandLine)".ToLowerInvariant(); if ($it.Kind -ne 'startup' -and $it.Path) { $k = "$($it.Path)|".ToLowerInvariant() }; if (-not $seen[$k]) { $seen[$k] = $true; $sum += $it.Delay } } }
    if ($script:BootReady -gt 0) { $sum = [Math]::Min($sum, $script:BootReady * 0.9) }
    return $sum
}
function Update-Impact($List) {
    $data = @(Get-ImpactData); $script:ImpactWhen = ''; $script:BootReady = 0.0
    if (-not $data.Count) { return }
    $script:ImpactWhen = $data[-1].When; $script:BootReady = Get-Median @($data | ForEach-Object { $_.Ready })
    foreach ($b in $data) {
        $kids = @{}; foreach ($p in $b.Procs) { if (-not $kids[$p.Parent]) { $kids[$p.Parent] = New-Object System.Collections.Generic.List[object] }; $kids[$p.Parent].Add($p) }
        $b | Add-Member -NotePropertyName Kids -NotePropertyValue $kids
    }
    foreach ($it in $List) {
        if (-not $it.Active -or -not $it.Path -or ($it.IsWindows -and $it.Kind -eq 'service')) { continue }
        $secs = @(); $cpu = 0.0; $io = 0.0; $found = $false
        foreach ($b in $data) {
            $q = New-Object System.Collections.Queue; $seen = @{}; $c = 0.0; $i = 0.0; $s = 0.0
            foreach ($p in (Find-ItemProcs $it.Path $it.CommandLine $b.Procs)) { $q.Enqueue($p) }
            while ($q.Count) {   # البرنامج مع كل ما شغّله / the program and everything it started
                $p = $q.Dequeue(); if ($seen[$p.Id]) { continue }; $seen[$p.Id] = $true
                $c += $p.Cpu; $i += $p.Io; $s += $p.Sec; if ($b.Kids[$p.Id]) { foreach ($k in $b.Kids[$p.Id]) { $q.Enqueue($k) } }
            }
            if ($seen.Count) { $found = $true; $cpu = $c; $io = $i; $secs += $s }
        }
        if ($found) { if ($data[-1].HasDelay) { Set-ItemImpact $it $cpu $io (Get-Median $secs) $secs.Count } else { Set-ItemImpact $it $cpu $io } }
    }
}
function Invoke-Scan {
    if ($script:Demo) { return , (New-DemoItems) }
    $list = New-Object System.Collections.Generic.List[BlItem]
    $script:FileCache = @{}

    Set-Status (T 'scan_procs') 3
    $procByPid = @{}; $procMem = @{}
    $procs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    foreach ($p in $procs) {
        $procByPid[[int]$p.ProcessId] = $p
        if ($p.ExecutablePath) { $k = $p.ExecutablePath.ToLowerInvariant(); $procMem[$k] = [double]$procMem[$k] + ([double]$p.WorkingSetSize / 1MB) }
    }

    # services
    $svcs = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)
    $pidCount = @{}
    foreach ($s in $svcs) { if ($s.ProcessId) { $pidCount[[int]$s.ProcessId] = [int]$pidCount[[int]$s.ProcessId] + 1 } }
    $n = 0
    foreach ($s in $svcs) {
        $n++; if ($n % 40 -eq 1) { Set-Status ((T 'scan_svcs') -f $n, $svcs.Count) (5 + 60 * $n / [Math]::Max(1, $svcs.Count)) }
        $it = New-Object BlItem
        $it.Kind = 'service'; $it.KindText = $script:KindText.service
        $it.Name = $s.Name
        $it.DisplayName = if ($s.DisplayName) { $s.DisplayName } else { $s.Name }
        $it.Description = "$($s.Description)"
        $it.CommandLine = "$($s.PathName)"
        $it.Path = Get-ExePath $s.PathName
        $it.Location = T 'loc_services'
        Set-ServiceState $it $s
        $fi = Get-FileInfoCached $it.Path
        $it.IsWindows = (Test-WindowsFile $it.Path $fi) -or (-not $it.Path)
        if ($it.IsWindows) { $it.Publisher = 'Microsoft Windows'; $it.Signature = T 'sig_windows' }
        else {
            $fi = Get-FileInfoCached $it.Path -CheckSignature
            $it.Publisher = if ($fi.Company) { $fi.Company } elseif ($fi.Signer) { $fi.Signer } else { T 'unknown' }
            $it.Signature = if ($fi.Sig) { $fi.Sig } elseif (-not $fi.Exists) { T 'file_missing' } else { '' }
        }
        if ($s.ProcessId -and $pidCount[[int]$s.ProcessId] -eq 1 -and $procByPid[[int]$s.ProcessId]) { $it.MemoryMB = [double]$procByPid[[int]$s.ProcessId].WorkingSetSize / 1MB }
        $it.MemoryText = Format-Mem $it.MemoryMB
        Resolve-Category $it $fi
        $list.Add($it)
    }

    # startup
    Set-Status (T 'scan_startup') 70
    $aCU = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
    $aLM = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
    $sources = @(
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run';             Approved = "$aCU\Run";   Loc = T 'loc_hkcu' },
        @{ Reg = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run';             Approved = "$aLM\Run";   Loc = T 'loc_hklm' },
        @{ Reg = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Approved = "$aLM\Run32"; Loc = T 'loc_wow' }
    )
    $entries = New-Object System.Collections.Generic.List[object]
    foreach ($src in $sources) {
        if (-not (Test-Path $src.Reg)) { continue }
        $key = Get-Item -LiteralPath $src.Reg
        foreach ($vn in $key.GetValueNames()) { if ($vn) { $entries.Add(@{ Name = $vn; Cmd = "$($key.GetValue($vn))"; Approved = $src.Approved; Loc = $src.Loc }) } }
    }
    $folders = @(
        @{ Dir = [Environment]::GetFolderPath('Startup');       Approved = "$aCU\StartupFolder"; Loc = T 'loc_fuser' },
        @{ Dir = [Environment]::GetFolderPath('CommonStartup'); Approved = "$aLM\StartupFolder"; Loc = T 'loc_fall' }
    )
    $shell = $null
    foreach ($f in $folders) {
        if (-not $f.Dir -or -not (Test-Path -LiteralPath $f.Dir)) { continue }
        foreach ($file in @(Get-ChildItem -LiteralPath $f.Dir -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
            $cmd = $file.FullName
            if ($file.Extension -eq '.lnk') {
                try {
                    if (-not $shell) { $shell = New-Object -ComObject WScript.Shell }
                    $lnk = $shell.CreateShortcut($file.FullName)
                    if ($lnk.TargetPath) { $cmd = ('"{0}" {1}' -f $lnk.TargetPath, $lnk.Arguments).Trim() }
                } catch { }
            }
            $entries.Add(@{ Name = $file.Name; Cmd = $cmd; Approved = $f.Approved; Loc = $f.Loc + ' (' + $f.Dir + ')' })
        }
    }
    foreach ($e in $entries) {
        $it = New-Object BlItem
        $it.Kind = 'startup'; $it.KindText = $script:KindText.startup
        $it.Name = $e.Name; $it.ValueName = $e.Name; $it.ApprovedKey = $e.Approved
        $it.CommandLine = $e.Cmd; $it.Path = Get-ExePath $e.Cmd; $it.Location = $e.Loc
        $fi = Get-FileInfoCached $it.Path -CheckSignature
        $it.DisplayName = [IO.Path]::GetFileNameWithoutExtension($e.Name); if (-not $it.DisplayName) { $it.DisplayName = $e.Name }
        $it.Description = $fi.Desc
        $it.IsWindows = Test-WindowsFile $it.Path $fi
        $it.Publisher = if ($fi.Company) { $fi.Company } elseif ($fi.Signer) { $fi.Signer } else { T 'unknown' }
        $it.Signature = if ($fi.Sig) { $fi.Sig } elseif (-not $fi.Exists) { T 'file_missing' } else { '' }
        $enabled = $true
        try {
            $v = (Get-ItemProperty -LiteralPath $e.Approved -Name $e.Name -ErrorAction Stop).($e.Name)
            if ($v -is [byte[]] -and $v.Length -gt 0) { $enabled = (($v[0] -band 1) -eq 0) }
        } catch { }
        Set-StartupState $it $enabled
        Set-RunState $it (Get-ItemMemory $it.Path $it.CommandLine $procs $procMem)
        Resolve-Category $it $fi
        $list.Add($it)
    }
    foreach ($it in (Get-StoreItems $procs)) { $list.Add($it) }

    # tasks
    Set-Status (T 'scan_tasks') 80
    $trigText = @{
        MSFT_TaskLogonTrigger = T 'tr_logon'; MSFT_TaskBootTrigger = T 'tr_boot'; MSFT_TaskDailyTrigger = T 'tr_daily'; MSFT_TaskWeeklyTrigger = T 'tr_weekly'
        MSFT_TaskTimeTrigger = T 'tr_time'; MSFT_TaskIdleTrigger = T 'tr_idle'; MSFT_TaskEventTrigger = T 'tr_event'
        MSFT_TaskSessionStateChangeTrigger = T 'tr_session'; MSFT_TaskRegistrationTrigger = T 'tr_reg'
    }
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        $full = "$($t.TaskPath)$($t.TaskName)"
        $isMs = $t.TaskPath -like '\Microsoft\*'
        if ($isMs -and -not $script:TaskRules.ContainsKey($full.ToLowerInvariant()) -and $full -notmatch 'telemetry|CEIP') { continue }
        $it = New-Object BlItem
        $it.Kind = 'task'; $it.KindText = $script:KindText.task
        $it.Name = $full; $it.DisplayName = $t.TaskName; $it.TaskPath = $t.TaskPath; $it.TaskName = $t.TaskName
        $it.Description = "$($t.Description)"; $it.Location = (T 'loc_task') + $t.TaskPath
        $act = @($t.Actions | Where-Object { $_.Execute }) | Select-Object -First 1
        if ($act) {
            $exe = [Environment]::ExpandEnvironmentVariables("$($act.Execute)".Trim('"'))
            $it.CommandLine = ('"{0}" {1}' -f $exe, $act.Arguments).Trim()
            $it.Path = Get-ExePath $it.CommandLine
        } else { $it.CommandLine = T 't_com' }
        $fi = Get-FileInfoCached $it.Path -CheckSignature
        $it.IsWindows = $isMs -or (Test-WindowsFile $it.Path $fi)
        $it.Publisher = if ($fi.Company) { $fi.Company } elseif ($t.Author) { "$($t.Author)" } else { T 'unknown' }
        $it.Signature = if ($fi.Sig) { $fi.Sig } elseif ($it.Path -and -not $fi.Exists) { T 'file_missing' } else { '' }
        $trig = @($t.Triggers | Where-Object { $_ -and $_.CimClass } | ForEach-Object { $x = $trigText["$($_.CimClass.CimClassName)"]; if ($x) { $x } else { T 't_other' } } | Select-Object -Unique)
        $state = "$($t.State)"
        $it.Active = ($state -ne 'Disabled')
        $it.RawStatus = $state; $it.RawStartMode = if ($it.Active) { 'Enabled' } else { 'Disabled' }
        $it.Status = switch ($state) { 'Running' { T 't_running' } 'Ready' { T 't_ready' } 'Disabled' { T 't_disabled' } default { $state } }
        $sep = if ($script:IsAr) { '، ' } else { ', ' }
        $it.StartMode = if (-not $it.Active) { T 't_disabled' } elseif ($trig.Count) { $trig -join $sep } else { T 't_notrigger' }
        $mem = Get-ItemMemory $it.Path $it.CommandLine $procs $procMem
        $it.MemoryMB = $mem; $it.MemoryText = Format-Mem $mem
        Resolve-Category $it $fi
        if ($t.TaskPath -eq $script:MonPath) { $it.Publisher = 'BootLens'; Set-Category $it 'neutral' (T 'r_own') }
        $list.Add($it)
    }

    # mark items disabled by me
    $mine = Read-Mine
    foreach ($it in $list) { $m = $mine[$it.Key]; if ($m) { $it.IsMine = $true; $it.DisabledOn = $m.Time } }

    try { Update-Impact $list } catch { }   # ملف قياس تالف لا يوقف الفحص / a damaged measurement file never stops the scan
    # أيقونات البرامج؛ عناصر ويندوز تأخذ شعار ويندوز من الواجهة / program icons; Windows items get the Windows logo in the UI
    Set-Status (T 'scan_icons') 92
    $script:IconCache = @{}
    foreach ($it in $list) { if (-not $it.IsWindows -and $it.Path -and -not $it.HasIcon) { $it.Icon = Get-AppIcon $it.Path } }
    Update-SeenItems $list
    return , $list
}

# ======================================================================
#  قائمة «ما عطّلته أنا» / "Disabled by me" list
# ======================================================================
function Get-ItemKey([string]$Kind, [string]$Name) { return [BlItem]::MakeKey($Kind, $Name) }

function Read-Mine {
    $h = @{}
    $j = Read-JsonFile $script:MineFile
    foreach ($r in @($j)) { if ($r.Kind -and $r.Name) { $h[(Get-ItemKey "$($r.Kind)" "$($r.Name)")] = $r } }
    return $h
}
function Save-Mine($H) {
    if ($script:Demo) { return }
    $arr = @($H.Values | Sort-Object Time -Descending)
    Write-JsonFile $script:MineFile $arr
}
function Add-Mine($It, [string]$Action, $Rec) {
    $h = Read-Mine
    if (-not $h.ContainsKey($It.Key)) {
        $h[$It.Key] = [pscustomobject]@{
            Key = $It.Key; Kind = $It.Kind; Name = $It.Name; Display = $It.DisplayName; Time = (Get-Date).ToString('yyyy-MM-dd HH:mm')
            Action = $Action; PrevStart = $Rec.PrevStart; PrevRunning = [bool]$Rec.PrevRunning
        }
        Save-Mine $h
    }
    $It.IsMine = $true; $It.DisabledOn = "$($h[$It.Key].Time)"
}
function Remove-Mine([string[]]$Keys) {
    $h = Read-Mine; $changed = $false
    foreach ($k in $Keys) { if ($h.ContainsKey($k)) { $h.Remove($k); $changed = $true } }
    if ($changed) { Save-Mine $h }
    if ($script:Items) { foreach ($it in $script:Items) { if ($Keys -contains $it.Key) { $it.IsMine = $false; $it.DisabledOn = $null } } }
}

# ======================================================================
#  الجديد مؤخراً / Recently added — remembers what every scan saw
# ======================================================================
# أرقام الإصدارات في الاسم تُهمل، فتحديث البرنامج لا يجعله «جديداً» / version numbers in names are ignored, so an update is not "new"
function Get-StableKey([string]$K) { return [regex]::Replace($K, '\d+(\.\d+){2,}', '#') }
function Get-SeenKey($It) { if ($It.Kind -eq 'startup') { return (Get-StableKey "$($It.Key)|$($It.ApprovedKey)") } return (Get-StableKey $It.Key) }
function Get-Fingerprint($It) {
    if ($It.Kind -eq 'service') { return '' }
    $p = if ($It.Path) { [IO.Path]::GetFileName("$($It.Path)") } else { "$($It.CommandLine)" }
    return "$p".ToLowerInvariant()
}
function Update-SeenItems($List) {
    $fmt = 'yyyy-MM-ddTHH:mm:ss'; $ci = [Globalization.CultureInfo]::InvariantCulture
    $now = Get-Date; $created = $null; $old = @{}
    $ver = 0; $wasAdmin = $false
    $j = Read-JsonFile $script:SeenFile
    if ($j) {
        try {
            $created = [datetime]::ParseExact("$($j.created)", $fmt, $ci); $ver = [int]$j.v; $wasAdmin = [bool]$j.admin
            foreach ($p in $j.items.PSObject.Properties) { $old[(Get-StableKey $p.Name)] = $p.Value }
        } catch { $created = $null; $old = @{} }
    }
    $script:FirstScan = ($null -eq $created)
    if ($script:FirstScan) { $created = $now }
    $limit = $now.AddDays(-$script:NewDays)
    $items = [ordered]@{}
    foreach ($it in $List) {
        if ($it.TaskPath -eq $script:MonPath) { continue }   # مهمة مِنظار نفسه / BootLens' own task
        $k = Get-SeenKey $it; $fp = Get-Fingerprint $it; $o = $old[$k]
        if ($o) {
            $f = "$($o.f)"; $m = "$($o.m)"
            if ($fp -and "$($o.p)" -and "$($o.p)" -ne $fp) { $m = $now.ToString($fmt, $ci) }   # نفس الاسم لكن برنامج مختلف / same entry, different program
        } else {
            # ما كان مخفياً عن الفحوصات السابقة ليس «جديداً»: مهام لا تظهر إلا للمسؤول، وتطبيقات المتجر قبل الإصدار 2.1
            # What earlier scans simply couldn't see is not "new": admin-only tasks, and Store apps before version 2.1
            $hidden = ($it.Kind -eq 'task' -and $script:IsAdmin -and -not $wasAdmin) -or ($ver -lt 2 -and (Test-StoreKey "$($it.ApprovedKey)"))
            $f = if ($hidden) { $created.ToString($fmt, $ci) } else { $now.ToString($fmt, $ci) }; $m = ''
        }
        $items[$k] = [ordered]@{ f = $f; p = $fp; m = $m }
        try {
            $fd = [datetime]::ParseExact($f, $fmt, $ci)
            $md = if ($m) { [datetime]::ParseExact($m, $fmt, $ci) } else { $null }
            if (-not $script:FirstScan -and $fd -gt $created.AddMinutes(1) -and $fd -gt $limit) {
                $it.IsNew = $true; $it.NewSince = $fd.ToString('yyyy-MM-dd HH:mm'); $it.NewNote = (T 'new_note') -f $it.NewSince
            } elseif ($md -and $md -gt $limit) {
                $it.IsNew = $true; $it.IsChanged = $true; $it.NewSince = $md.ToString('yyyy-MM-dd HH:mm'); $it.NewNote = (T 'changed_note') -f $it.NewSince
            }
        } catch { }
    }
    if ($script:Demo -or $Snapshot) { return }   # وضع الاختبار لا يكتب شيئاً / test snapshots write nothing
    # نتذكر الغائب 60 يوماً، حتى لا يصبح «جديداً» إذا عاد (مثل المهام التي لا تظهر بدون صلاحيات المسؤول)
    # Missing items are remembered for 60 days, so they are not "new" when they return (e.g. tasks hidden without admin rights)
    foreach ($k in $old.Keys) {
        if ($items.Contains($k)) { continue }
        $o = $old[$k]; $l = "$($o.l)"; if (-not $l) { $l = $now.ToString($fmt, $ci) }
        try { if ([datetime]::ParseExact($l, $fmt, $ci) -gt $now.AddDays(-60)) { $items[$k] = [ordered]@{ f = "$($o.f)"; p = "$($o.p)"; m = "$($o.m)"; l = $l } } } catch { }
    }
    try { Write-JsonFile $script:SeenFile ([ordered]@{ v = 2; admin = ($wasAdmin -or $script:IsAdmin); created = $created.ToString($fmt, $ci); items = $items }) -Compress } catch { }
}

# ======================================================================
#  التغييرات / Changes, log & restore
# ======================================================================
# المفاتيح الوحيدة المسموح الكتابة فيها / the only registry keys the app may ever write to
$script:ApprovedKeys = @(
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'
)
# تطبيقات المتجر: مفتاح لكل تطبيق تحت هذا المسار فقط / Store apps: one key per app, only below this path
$script:StoreRoot = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
function Test-StoreKey([string]$Key) { return ($Key -match ('^' + [regex]::Escape($script:StoreRoot) + '\\[\w.\-]{3,100}_[a-z0-9]{13}\\[^\\/*?\[\]"]{1,120}$')) }
$script:StartModes = @('Auto', 'DelayedAuto', 'Manual', 'Disabled', 'Unknown')

function Read-ChangeLog { $j = Read-JsonFile $script:ChangeLog; return @(@($j) | Where-Object { $_ }) }
function New-ChangeRecord($It, [string]$Action) {
    return [pscustomobject][ordered]@{
        Time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'); Kind = $It.Kind; Name = $It.Name; Display = $It.DisplayName
        Action = $Action; PrevStart = $It.RawStartMode; PrevRunning = ($It.RawStatus -eq 'Running'); PrevActive = $It.Active
        ApprovedKey = $It.ApprovedKey; ValueName = $It.ValueName; TaskPath = $It.TaskPath; TaskName = $It.TaskName
    }
}
# مفتاح السجل: نفس الاسم قد يوجد في أكثر من مكان / log key: the same name can exist in more than one place
function Get-LogKey($R) { return (Get-ItemKey "$($R.Kind)" "$($R.Name)") + '|' + "$($R.ApprovedKey)" }
function Save-ChangeRecord($Rec, $It) {
    if ($script:Demo) { return }
    $all = @(Read-ChangeLog) + $Rec; $k = Get-LogKey $Rec
    if ($Rec.Action -notin 'stop', 'start') {
        # عاد العنصر لحالته الأصلية؟ لم يبقَ شيء للتراجع عنه / back to its original state? then nothing is left to undo
        $first = $all | Where-Object { (Get-LogKey $_) -eq $k } | Select-Object -First 1
        $same = if ($It.Kind -eq 'service') { "$($first.PrevStart)" -eq "$($It.RawStartMode)" } else { [bool]$first.PrevActive -eq [bool]$It.Active }
        if ($same) { $all = @($all | Where-Object { (Get-LogKey $_) -ne $k }) }
    }
    Write-JsonFile $script:ChangeLog @($all)
}
# أول سجل لكل عنصر هو حالته الأصلية / the first record of each item holds its original state
function Get-UndoList($Log) {
    $seen = @{}
    foreach ($r in $Log) { $k = Get-LogKey $r; if (-not $seen[$k]) { $seen[$k] = $true; $r } }
}
function Test-ServiceName([string]$Name) { return [bool]($Name -and $Name.Length -le 256 -and $Name -notmatch '[\\/"\x00-\x1f]') }

# ملفات السجل قابلة للكتابة من أي برنامج يعمل باسمك، فلا نثق بها قبل التحقق
# The log files are writable by any program running as you, so nothing in them is trusted blindly
# هل العنصر مصنّف «مهم» في آخر فحص؟ (يشمل برامج الحماية التي تُعرف بالنمط) / is the item Important in the latest scan? (covers security software matched by pattern)
function Test-CriticalNow($R) {
    if (-not $script:Items) { return $false }
    $k = Get-ItemKey "$($R.Kind)" "$($R.Name)"
    foreach ($x in $script:Items) { if ($x.Key -eq $k) { return ($x.CatKey -eq 'critical') } }
    return $false
}
function Test-ChangeRecord($R) {
    switch ("$($R.Kind)") {
        'service' {
            if (-not (Test-ServiceName "$($R.Name)") -or "$($R.PrevStart)" -notin $script:StartModes) { return $false }
            if ("$($R.PrevStart)" -eq 'Disabled') {
                $rule = $script:SvcRules[("$($R.Name)" -replace '_[0-9a-f]{4,}$', '').ToLowerInvariant()]
                if ($rule -and $rule.Cat -eq 'critical') { return $false }   # الاسترجاع لا يعطّل خدمة مهمة أبداً / never disables a critical service
                if (Test-CriticalNow $R) { return $false }
            }
            return $true
        }
        'startup' {
            if (-not [bool]$R.PrevActive -and (Test-CriticalNow $R)) { return $false }
            if (Test-StoreKey "$($R.ApprovedKey)") { return ("$($R.ValueName)" -eq 'State') }
            return [bool](($script:ApprovedKeys -contains "$($R.ApprovedKey)") -and "$($R.ValueName)" -and "$($R.ValueName)".Length -le 260)
        }
        'task' {
            $tp = "$($R.TaskPath)"; $tn = "$($R.TaskName)"
            if (-not $tp.StartsWith('\') -or -not $tn -or $tn -match '[\\/]') { return $false }
            if (-not [bool]$R.PrevActive -and (Test-CriticalNow $R)) { return $false }
            if (-not $R.PrevActive -and $tp -like '\Microsoft\*') {
                $full = ($tp + $tn).ToLowerInvariant()
                if (-not $script:TaskRules.ContainsKey($full) -and $full -notmatch 'telemetry|ceip') { return $false }
            }
            return $true
        }
    }
    return $false
}

function Test-ServiceExists([string]$Name) { return (@([ServiceProcess.ServiceController]::GetServices() | Where-Object { $_.ServiceName -eq $Name }).Count -gt 0) }
# لاحقة خدمات المستخدم تتغير مع كل تسجيل دخول / the suffix of per-user services changes at every sign-in
function Resolve-ServiceName([string]$Name) {
    $base = $Name -replace '_[0-9a-f]{4,}$', ''
    if ($base -eq $Name -or (Test-ServiceExists $Name)) { return $Name }
    $m = [ServiceProcess.ServiceController]::GetServices() | Where-Object { $_.ServiceName -match ('^' + [regex]::Escape($base) + '_[0-9a-f]{4,}$') } | Select-Object -First 1
    if ($m) { return $m.ServiceName }
    return $Name
}
function Set-ServiceTemplate([string]$Name, [string]$Mode) {
    $base = $Name -replace '_[0-9a-f]{4,}$', ''
    if ($base -eq $Name -or -not (Test-ServiceName $base)) { return $false }
    $key = 'HKLM:\SYSTEM\CurrentControlSet\Services\' + $base
    try {
        $type = [int](Get-ItemProperty -LiteralPath $key -Name Type -ErrorAction Stop).Type
        if (-not ($type -band 0x40)) { return $false }   # 0x40 = خدمة مستخدم / per-user service
        $v = @{ 'auto' = 2; 'delayed-auto' = 2; 'demand' = 3; 'disabled' = 4 }[$Mode]
        Set-ItemProperty -LiteralPath $key -Name Start -Value $v -Type DWord -ErrorAction Stop
        return $true
    } catch { return $false }
}
function Set-ServiceStartType([string]$Name, [string]$Mode) {
    if (-not (Test-ServiceName $Name) -or $Mode -notin 'auto', 'delayed-auto', 'demand', 'disabled') { throw (T 'm_bad_target') }
    # خدمات المستخدم (مثل CDPUserSvc_3f1a2) تُنسخ من قالب مع كل تسجيل دخول، فنغيّر القالب أيضاً ليبقى التغيير
    # Per-user services are re-created from a template at every sign-in, so the template is changed too or the change would be lost
    if ((Set-ServiceTemplate $Name $Mode) -and -not (Test-ServiceExists $Name)) { return }
    $sc = Join-Path ([Environment]::GetFolderPath('System')) 'sc.exe'
    $out = & $sc config "$Name" start= $Mode
    if ($LASTEXITCODE -ne 0) { throw ((T 'm_sc_err') -f $Name, $LASTEXITCODE, (($out | Where-Object { $_ }) -join ' ')) }
}
function ConvertTo-ScMode([string]$Raw) {
    switch ($Raw) { 'Auto' { 'auto' } 'DelayedAuto' { 'delayed-auto' } 'Manual' { 'demand' } 'Disabled' { 'disabled' } default { 'demand' } }
}
# بالاسم الحرفي (بدون أحرف بدل)، ولا ننتظر للأبد: خدمة عالقة لا تجمّد البرنامج
# By exact name (no wildcards), and never waiting forever: a stuck service can't freeze the app
function Stop-ServiceExact([string]$Name, [switch]$Quiet) {
    if (-not (Test-ServiceName $Name)) { throw (T 'm_bad_target') }
    $s = New-Object System.ServiceProcess.ServiceController($Name)
    try {
        if ("$($s.Status)" -eq 'Stopped') { return }
        Stop-Service -InputObject $s -Force -NoWait -ErrorAction Stop
        $s.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(12))
    } catch {
        if ($Quiet) { return }
        $x = $_.Exception; while ($x.InnerException) { $x = $x.InnerException }
        if ($x -is [System.ServiceProcess.TimeoutException]) { throw (T 'm_svc_slow') }
        throw $x.Message
    }
}
function Start-ServiceExact([string]$Name, [switch]$Quiet) {
    if (-not (Test-ServiceName $Name)) { throw (T 'm_bad_target') }
    $s = New-Object System.ServiceProcess.ServiceController($Name)
    try {
        if ("$($s.Status)" -eq 'Running') { return }
        $s.Start(); $s.WaitForStatus('Running', [TimeSpan]::FromSeconds(15))
    } catch {
        if ($Quiet) { return }
        $x = $_.Exception; while ($x.InnerException) { $x = $x.InnerException }
        if ($x -is [System.ServiceProcess.TimeoutException]) { throw (T 'm_svc_slow') }
        throw $x.Message
    }
}
function Set-StartupApproved([string]$Key, [string]$Name, [bool]$Enable) {
    if (Test-StoreKey $Key) {
        # نفس مفتاح «مدير المهام» لتطبيقات المتجر / the same switch Task Manager uses for Store apps
        if ($Name -ne 'State' -or -not (Test-Path -LiteralPath $Key)) { throw (T 'm_bad_target') }
        if ([int](Get-ItemProperty -LiteralPath $Key -Name State -ErrorAction Stop).State -in 3, 4) { throw (T 'm_policy') }
        Set-ItemProperty -LiteralPath $Key -Name State -Value $(if ($Enable) { 2 } else { 1 }) -Type DWord -ErrorAction Stop
        return
    }
    if ($script:ApprovedKeys -notcontains $Key -or -not $Name) { throw (T 'm_bad_target') }
    if (-not (Test-Path -LiteralPath $Key)) { New-Item -Path $Key -Force | Out-Null }
    if ($Enable) { $bytes = [byte[]](2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) }
    else { $bytes = [byte[]](@(3, 0, 0, 0) + [BitConverter]::GetBytes((Get-Date).ToFileTime())) }
    New-ItemProperty -LiteralPath $Key -Name $Name -Value $bytes -PropertyType Binary -Force | Out-Null
}
function Get-TaskExact([string]$Path, [string]$Name) {
    return (Get-ScheduledTask -TaskPath $Path -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -eq $Path -and $_.TaskName -eq $Name } | Select-Object -First 1)
}
function Set-TaskEnabled([string]$Path, [string]$Name, [bool]$Enable) {
    $t = Get-TaskExact $Path $Name
    if (-not $t) { throw (T 'm_bad_target') }
    if ($Enable) { Enable-ScheduledTask -InputObject $t -ErrorAction Stop | Out-Null } else { Disable-ScheduledTask -InputObject $t -ErrorAction Stop | Out-Null }
}
function Update-ServiceItem($It) {
    $n = "$($It.Name)".Replace('\', '\\').Replace("'", "\'")
    $s = Get-CimInstance Win32_Service -Filter ("Name='{0}'" -f $n) -ErrorAction SilentlyContinue
    if ($s) { Set-ServiceState $It $s }
}
function Update-TaskItem($It) {
    $state = "$((Get-TaskExact $It.TaskPath $It.TaskName).State)"
    $It.Active = ($state -ne 'Disabled'); $It.RawStartMode = if ($It.Active) { 'Enabled' } else { 'Disabled' }
    $It.RawStatus = $state
    $It.Status = switch ($state) { 'Running' { T 't_running' } 'Disabled' { T 't_disabled' } default { T 't_ready' } }
    $It.StartMode = if ($It.Active) { T 't_enabled' } else { T 't_disabled' }
}
function Test-NeedsAdmin($It) { if ($It.Kind -eq 'startup') { return ($It.ApprovedKey -like 'HKLM:*') }; return $true }

# وضع العرض: يغيّر الحالة في الذاكرة فقط / demo mode: changes the in-memory state only
function Invoke-DemoAction($It, [string]$Action) {
    $svc = ($It.Kind -eq 'service')
    switch ($Action) {
        'disable' {
            $It.Active = $false; $It.RawStartMode = 'Disabled'; $It.StartMode = if ($svc) { T 'sm_Disabled' } else { T 'su_disabled' }
            $It.RawStatus = 'Stopped'; $It.Status = if ($svc) { T 'st_Stopped' } else { T 'su_notrunning' }
        }
        'manual' { $It.RawStartMode = 'Manual'; $It.StartMode = T 'sm_Manual' }
        'stop'   { $It.RawStatus = 'Stopped'; $It.Status = T 'st_Stopped' }
        'start'  { $It.RawStatus = 'Running'; $It.Status = T 'st_Running' }
        default  { $It.Active = $true; $It.RawStartMode = if ($svc) { 'Auto' } else { 'Enabled' }; $It.StartMode = if ($svc) { T 'sm_Auto' } else { T 'su_enabled' } }
    }
    if ($Action -in 'disable', 'manual') { $It.IsMine = $true; $It.DisabledOn = (Get-Date).ToString('yyyy-MM-dd HH:mm') }
    if ($Action -in 'enable', 'auto', 'revert') { $It.IsMine = $false; $It.DisabledOn = $null }
}

# returns 'ok' | 'blocked' or throws. يُسجَّل التغيير فقط بعد نجاحه / a change is recorded only after it succeeded
function Invoke-ItemAction($It, [string]$Action) {
    $harmful = $Action -in @('disable', 'stop', 'manual')
    if ($harmful -and $It.CatKey -eq 'critical' -and -not $script:chkExpert.IsChecked) { return 'blocked' }
    if ($script:Demo) { Invoke-DemoAction $It $Action; return 'ok' }
    if ((Test-NeedsAdmin $It) -and -not $script:IsAdmin) { throw (T 'm_need_admin') }
    $rec = New-ChangeRecord $It $Action
    $mineRec = if ($Action -eq 'revert') { (Read-Mine)[$It.Key] } else { $null }
    switch ($It.Kind) {
        'service' {
            switch ($Action) {
                'disable' { Set-ServiceStartType $It.Name 'disabled'; Stop-ServiceExact $It.Name -Quiet }
                'manual'  { Set-ServiceStartType $It.Name 'demand' }
                'auto'    { Set-ServiceStartType $It.Name 'auto' }
                'stop'    { Stop-ServiceExact $It.Name }
                'start'   { Start-ServiceExact $It.Name }
                'revert'  {
                    # القيمة المحفوظة تُتحقق منها، والإرجاع لا يعيد خدمة لوضع «معطّل» / the saved value is validated; revert never re-disables
                    $prev = "$($mineRec.PrevStart)"
                    if ($prev -notin $script:StartModes -or $prev -eq 'Disabled') { $prev = 'Manual' }
                    Set-ServiceStartType $It.Name (ConvertTo-ScMode $prev)
                    if ($mineRec -and $mineRec.PrevRunning -eq $true) { Start-ServiceExact $It.Name -Quiet }
                }
            }
            Update-ServiceItem $It
        }
        'startup' {
            if ($Action -in @('enable', 'revert')) { Set-StartupApproved $It.ApprovedKey $It.ValueName $true; Set-StartupState $It $true }
            elseif ($Action -eq 'disable') { Set-StartupApproved $It.ApprovedKey $It.ValueName $false; Set-StartupState $It $false }
        }
        'task' {
            Set-TaskEnabled $It.TaskPath $It.TaskName ($Action -in @('enable', 'revert'))
            Update-TaskItem $It
        }
    }
    Save-ChangeRecord $rec $It
    if ($Action -in @('disable', 'manual')) { Add-Mine $It $Action $rec }
    if ($Action -in @('enable', 'auto', 'revert')) { Remove-Mine @($It.Key); Add-SelfChange $It.Name }
    return 'ok'
}

function Restore-AllChanges {
    $log = @(Read-ChangeLog)
    if (-not $log.Count) { Show-Msg (T 'm_no_changes') | Out-Null; return }
    if ("$(Show-Msg ((T 'm_restore_confirm') -f @(Get-UndoList $log).Count) 'Question' 'YesNo')" -ne 'Yes') { return }
    $good = @($log | Where-Object { Test-ChangeRecord $_ })
    $valid = @(Get-UndoList $good)
    # سجلات الإرجاع القديمة ليست تلاعباً / old "restore" records are not tampering
    $bad = @($log | Where-Object { $good -notcontains $_ -and "$($_.Action)" -notin 'revert', 'enable', 'auto' }).Count
    $needAdmin = @($valid | Where-Object { $_.Kind -ne 'startup' -or "$($_.ApprovedKey)" -like 'HKLM:*' }).Count
    if ($needAdmin -and -not $script:IsAdmin) { Show-Msg (T 'm_need_admin') 'Warning' | Out-Null; return }
    $ok = 0; $fail = New-Object System.Collections.Generic.List[string]; $keys = New-Object System.Collections.Generic.List[string]
    $kept = New-Object System.Collections.Generic.List[object]
    for ($i = $valid.Count - 1; $i -ge 0; $i--) {
        $r = $valid[$i]
        try {
            switch ($r.Kind) {
                'service' { $sn = Resolve-ServiceName $r.Name; Set-ServiceStartType $sn (ConvertTo-ScMode $r.PrevStart); if ($r.PrevRunning -eq $true) { Start-ServiceExact $sn -Quiet } }
                'startup' { Set-StartupApproved $r.ApprovedKey $r.ValueName ([bool]$r.PrevActive) }
                'task'    { Set-TaskEnabled $r.TaskPath $r.TaskName ([bool]$r.PrevActive) }
            }
            $ok++; $keys.Add((Get-ItemKey "$($r.Kind)" "$($r.Name)"))
        } catch { $fail.Add("• $($r.Display): $($_.Exception.Message)"); $kept.Insert(0, $r) }
    }
    Remove-Mine $keys.ToArray(); Add-SelfChange @($valid | ForEach-Object { $_.Name })
    Move-Item -LiteralPath $script:ChangeLog -Destination (Join-Path $script:DataDir ('changes-restored-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date))) -Force
    # ما فشل يبقى في السجل لإعادة المحاولة / failures stay in the log so they can be retried
    Remove-JsonFile $script:ChangeLog
    if ($kept.Count) { Write-JsonFile $script:ChangeLog @($kept.ToArray()) }
    $msg = (T 'm_restored') -f $ok
    if ($fail.Count) { $msg += "`n`n" + (T 'm_restore_failed') + "`n" + (($fail | Select-Object -First 10) -join "`n") + ((T 'm_restore_kept') -f $kept.Count) }
    if ($bad) { $msg += (T 'm_tamper') -f $bad }
    Show-Msg $msg | Out-Null
    Start-Rescan
}

# ======================================================================
#  المتابعة التلقائية: قياس كل إقلاع + تنبيه عند إضافة برنامج للإقلاع
#  Automatic monitoring: measures every boot + tells you when something joins startup
#  مهمة مجدولة بصلاحيات عادية تعمل ثوانيَ ثم تنتهي؛ لا يبقى شيء يعمل في الخلفية / a scheduled task with normal rights that runs for seconds; nothing stays in the background
# ======================================================================
$script:MonPath = '\BootLens\'; $script:MonName = 'Monitor'
$script:WatchScript = @'
# BootLens monitor / مراقب مِنظار
# Runs for a few seconds after sign-in and every 30 minutes, as a normal user (never as administrator), then closes.
# يعمل ثوانيَ بعد تسجيل الدخول ثم كل 30 دقيقة بصلاحيات عادية، ثم يغلق نفسه. لا يتصل بالإنترنت ولا يغيّر شيئاً في الجهاز.
#  1) measures how long the PC took to become ready, and what each program used meanwhile -> boots.json, impact.json
#  2) shows a Windows notification when something new starts with Windows, or turns itself back on -> watch.json
$ErrorActionPreference = 'SilentlyContinue'
$dir = $PSScriptRoot; $utf = New-Object Text.UTF8Encoding($true); $iso = 'yyyy-MM-ddTHH:mm:ss'; $ci = [Globalization.CultureInfo]::InvariantCulture
function Read-J([string]$F) { foreach ($x in '', '.bak') { $p = (Join-Path $dir $F) + $x; if (Test-Path -LiteralPath $p) { try { return , (ConvertFrom-Json ([IO.File]::ReadAllText($p))) } catch { } } } return $null }
function Write-J([string]$F, $O) {
    $p = Join-Path $dir $F; [IO.File]::WriteAllText("$p.tmp", (ConvertTo-Json -InputObject $O -Depth 5 -Compress), $utf)
    if (Test-Path -LiteralPath $p) { [IO.File]::Replace("$p.tmp", $p, "$p.bak") } else { [IO.File]::Move("$p.tmp", $p) }
}
$set = Read-J 'settings.json'; $ar = ("$($set.Language)" -ne 'en')

# ---------------- 1) boot measurement ----------------
function Get-Load {
    $c = Get-CimInstance Win32_PerfRawData_PerfOS_Processor -Filter "Name='_Total'"; $d = Get-CimInstance Win32_PerfRawData_PerfDisk_PhysicalDisk -Filter "Name='_Total'"
    return , @([double]$c.PercentProcessorTime, [double]$c.Timestamp_Sys100NS, [double]$d.PercentIdleTime, [double]$d.Timestamp_Sys100NS)
}
# Every busy second between sign-in and "ready" is divided among the programs, by their share of the processor and disk work in it.
# كل ثانية انشغال بين الدخول والجاهزية تُقسم على البرامج حسب نصيبها من عمل المعالج والقرص فيها.
function Get-Procs {
    $h = @{}
    foreach ($p in Get-CimInstance -Query 'SELECT ProcessId,UserModeTime,KernelModeTime,ReadTransferCount,WriteTransferCount,CreationDate FROM Win32_Process') {
        if ($p.ProcessId) { $h["$($p.ProcessId)|$(if ($p.CreationDate) { $p.CreationDate.Ticks })"] = @(([double]$p.UserModeTime + [double]$p.KernelModeTime), ([double]$p.ReadTransferCount + [double]$p.WriteTransferCount), $p.CreationDate) }
    }
    return $h
}
function Add-Share($Own, $Prev, $Cur, [double]$Sec, [double]$CpuBusy, [double]$DiskBusy, $From) {
    $d = @{}; $tc = 0.0; $ti = 0.0
    foreach ($k in $Cur.Keys) {
        $n = $Cur[$k]; $o = $Prev[$k]
        if (-not $o) { if ($From -and (-not $n[2] -or $n[2] -lt $From)) { continue }; $o = @(0.0, 0.0) }   # just started: everything it did counts
        $c = [Math]::Max(0, $n[0] - $o[0]); $i = [Math]::Max(0, $n[1] - $o[1]); if ($c -or $i) { $d[$k] = @($c, $i); $tc += $c; $ti += $i }
    }
    $wc = if ($tc) { $CpuBusy } else { 0 }; $wi = if ($ti) { $DiskBusy } else { 0 }; if ($wc + $wi -le 0) { return }
    foreach ($k in $d.Keys) { $s = 0.0; if ($wc) { $s += $wc * $d[$k][0] / $tc }; if ($wi) { $s += $wi * $d[$k][1] / $ti }; $Own[$k] = [double]$Own[$k] + $Sec * $s / ($wc + $wi) }
}
function Measure-Boot {
    $me = Get-CimInstance Win32_Process -Filter "ProcessId=$PID"
    $ex = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | Where-Object { $_.SessionId -eq $me.SessionId } | Sort-Object CreationDate | Select-Object -First 1
    if (-not $ex) { return }
    $in = $ex.CreationDate
    if (((Get-Date) - $in).TotalMinutes -gt 8) { return }                       # not right after sign-in
    $ev = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Boot'; Id = 27 } -MaxEvents 1
    if (-not $ev -or ($in - $ev.TimeCreated).TotalMinutes -gt 30 -or $in -lt $ev.TimeCreated.AddSeconds(-5)) { return }   # signed in again without a boot
    $key = $in.ToString($iso, $ci); $boots = @(Read-J 'boots.json' | ForEach-Object { $_ } | Where-Object { $_ })
    if ($boots | Where-Object { $_.t -eq $key }) { return }
    # ready = the processor and the disk have been at least 80% idle for 10 seconds in total (the way Windows itself defines it)
    $own = @{}; $since = $in.AddSeconds(-5)
    $idle = 0.0; $a = Get-Load; $pa = Get-Procs; $capped = $false
    Add-Share $own @{} $pa ([Math]::Min(60, ((Get-Date) - $in).TotalSeconds)) 0.5 0.5 $since    # from sign-in until this first look
    while ($idle -lt 10) {
        Start-Sleep -Milliseconds 1500
        $b = Get-Load; $pb = Get-Procs; $dt = ($b[1] - $a[1]) / 1e7
        if ($dt -gt 0) {
            $cpu = ($b[0] - $a[0]) / ($b[1] - $a[1]); $dsk = if ($b[3] -gt $a[3]) { ($b[2] - $a[2]) / ($b[3] - $a[3]) } else { 1 }
            if ($cpu -ge 0.8 -and $dsk -ge 0.8) { $idle += $dt } else { Add-Share $own $pa $pb $dt (1 - $cpu) (1 - $dsk) $since }
        }
        $a = $b; $pa = $pb
        if (((Get-Date) - $in).TotalSeconds -gt 240) { $capped = $true; break }
    }
    $sec = [Math]::Round(((Get-Date) - $in).TotalSeconds - $(if ($capped) { 0 } else { 10 }), 1)
    $full = ([int]$ev.Properties[0].Value -eq 0)
    $from = if ($full) { $ev.TimeCreated } else { $in.AddSeconds(-5) }
    $hosts = '^(powershell|pwsh|cmd|wscript|cscript|mshta|rundll32|regsvr32|python|pythonw|java|javaw|node|msiexec)\.exe$'
    $list = foreach ($p in Get-CimInstance Win32_Process) {
        if (-not $p.CreationDate -or $p.CreationDate -lt $from -or $p.ProcessId -in $PID, $me.ParentProcessId) { continue }
        $c = ($p.UserModeTime + $p.KernelModeTime) / 1e7; $io = ($p.ReadTransferCount + $p.WriteTransferCount) / 1MB
        $s = [double]$own["$($p.ProcessId)|$($p.CreationDate.Ticks)"]
        if ($c -lt 0.05 -and $io -lt 1 -and $s -lt 0.05) { continue }
        [ordered]@{ n = $p.Name; p = "$($p.ExecutablePath)"; c = $(if ($p.Name -match $hosts) { "$($p.CommandLine)" } else { '' }); id = [int]$p.ProcessId; pp = [int]$p.ParentProcessId; cpu = [Math]::Round($c, 2); io = [Math]::Round($io, 1); s = [Math]::Round($s, 2) }
    }
    # the last 5 boots are kept, so one odd boot does not decide the result
    $j = Read-J 'impact.json'; $hist = @(@($j.boots) | Where-Object { $_ -and $_.t }) + [pscustomobject][ordered]@{ t = $key; ready = $sec; procs = @($list) }
    Write-J 'impact.json' ([ordered]@{ v = 2; boots = @($hist | Select-Object -Last 5) })
    $boots += [pscustomobject][ordered]@{ t = $key; sec = $sec; capped = $capped; type = $(if ($full) { 'full' } else { 'fast' }) }
    Write-J 'boots.json' @($boots | Select-Object -Last 60)
}
try { Measure-Boot } catch { }

# ---------------- 2) what starts with Windows? ----------------
$adv = 'Software\Microsoft\Windows\CurrentVersion'
function Test-On([string]$Key, [string]$Name) { $v = (Get-Item -LiteralPath $Key).GetValue($Name); return -not ($v -is [byte[]] -and $v.Length -and ($v[0] -band 1)) }
function Get-Exe([string]$C) {
    $c = [Environment]::ExpandEnvironmentVariables($C.Trim())
    if ($c -match '^"([^"]+)"') { return $Matches[1] }
    if ($c -match '^(.+?\.(exe|com|bat|cmd|vbs|js|ps1|scr))(\s|,|$)') { return $Matches[1] }
    return ($c -split '\s+')[0]
}
function Get-Entries {
    foreach ($r in @(@("HKCU:\$adv\Run", "HKCU:\$adv\Explorer\StartupApproved\Run"), @("HKLM:\$adv\Run", "HKLM:\$adv\Explorer\StartupApproved\Run"), @("HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run", "HKLM:\$adv\Explorer\StartupApproved\Run32"))) {
        $k = Get-Item -LiteralPath $r[0]; if (-not $k) { continue }
        foreach ($n in $k.GetValueNames()) { if ($n) { @{ K = "run|$($r[0])|$n"; Id = $n; Name = $n; Cmd = "$($k.GetValue($n))"; On = (Test-On $r[1] $n) } } }
    }
    foreach ($f in @(@('Startup', 'HKCU'), @('CommonStartup', 'HKLM'))) {
        $d = [Environment]::GetFolderPath($f[0]); if (-not $d) { continue }
        foreach ($x in Get-ChildItem -LiteralPath $d -File -Force | Where-Object { $_.Name -ne 'desktop.ini' }) {
            $c = $x.FullName; if ($x.Extension -eq '.lnk') { $l = (New-Object -ComObject WScript.Shell).CreateShortcut($x.FullName); if ($l.TargetPath) { $c = '"' + $l.TargetPath + '" ' + $l.Arguments } }
            @{ K = "folder|$($f[0])|$($x.Name)"; Id = $x.Name; Name = $x.BaseName; Cmd = $c; On = (Test-On "$($f[1]):\$adv\Explorer\StartupApproved\StartupFolder" $x.Name) }
        }
    }
    $root = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
    foreach ($a in Get-ChildItem -LiteralPath $root) { foreach ($t in Get-ChildItem -LiteralPath $a.PSPath) { $s = $t.GetValue('State'); if ($s -is [int]) { @{ K = "store|$($a.PSChildName)|$($t.PSChildName)"; Id = "$($a.PSChildName)!$($t.PSChildName)"; Name = (($a.PSChildName -split '_')[0] -split '\.')[-1]; Fam = $a.PSChildName; Cmd = ''; On = ($s -in 2, 4) } } } }
    # third-party scheduled tasks that run at sign-in or at boot
    $sv = New-Object -ComObject Schedule.Service; $sv.Connect(); $q = New-Object Collections.Queue; $q.Enqueue($sv.GetFolder('\'))
    while ($q.Count) {
        $fo = $q.Dequeue(); foreach ($s in $fo.GetFolders(0)) { if ($s.Path -notlike '\Microsoft*' -and $s.Path -ne '\BootLens') { $q.Enqueue($s) } }
        foreach ($t in $fo.GetTasks(1)) {
            $def = $t.Definition; if (-not @($def.Triggers | Where-Object { $_.Type -in 8, 9 }).Count) { continue }
            $x = @($def.Actions | Where-Object { $_.Type -eq 0 })[0]
            @{ K = "task|$($t.Path)"; Id = $t.Path; Name = $t.Name; Cmd = $(if ($x) { '"' + "$($x.Path)".Trim('"') + '" ' + $x.Arguments } else { '' }); On = [bool]$t.Enabled }
        }
    }
    # services of installed programs that start automatically
    foreach ($s in Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services') {
        if (-not ($s.GetValue('Type') -band 0x30) -or $s.GetValue('Type') -band 0x40) { continue }
        $im = "$($s.GetValue('ImagePath'))"; $e = Get-Exe $im; if (-not $e -or $e -match '(?i)^(\\SystemRoot|\\\?\?\\C:\\Windows|system32)\\' -or $e -like "$env:SystemRoot\*") { continue }
        $dn = "$($s.GetValue('DisplayName'))"; if (-not $dn -or $dn.StartsWith('@')) { $dn = $s.PSChildName }
        @{ K = "service|$($s.PSChildName)"; Id = $s.PSChildName; Name = $dn; Cmd = $im; On = ($s.GetValue('Start') -eq 2) }
    }
}
function Test-Local([string]$P) { return ($P -match '^[A-Za-z]:\\' -and "$((New-Object IO.DriveInfo $P.Substring(0, 3)).DriveType)" -ne 'Network') }
function Show-Toast([string]$Title, [string]$Body, [bool]$Open) {
    $x = { param($s) [Security.SecurityElement]::Escape(("$s" -replace '[\x00-\x08\x0B\x0C\x0E-\x1F]', '')) }
    $btn = if ($Open) { '<actions><action activationType="protocol" arguments="bootlens:" content="' + $(if ($ar) { 'راجعه في مِنظار' } else { 'Review in BootLens' }) + '"/><action activationType="system" arguments="dismiss" content="' + $(if ($ar) { 'تجاهل' } else { 'Dismiss' }) + '"/></actions>' } else { '' }
    $launch = if ($Open) { ' activationType="protocol" launch="bootlens:"' } else { '' }
    [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
    [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
    $d = New-Object Windows.Data.Xml.Dom.XmlDocument
    $d.LoadXml("<toast$launch><visual><binding template=`"ToastGeneric`"><text>$(& $x $Title)</text><text>$(& $x $Body)</text></binding></visual>$btn</toast>")
    [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('oPrelance.BootLens').Show((New-Object Windows.UI.Notifications.ToastNotification $d))
}
$norm = { param($k) [regex]::Replace("$k", '\d+(\.\d+){2,}', '#') }
$now = Get-Date; $old = Read-J 'watch.json'; $items = [ordered]@{}; $news = @()
$self = @(Read-J 'self.json' | ForEach-Object { $_ })     # changes you made yourself in BootLens need no alert
$all = @(Get-Entries)
if (-not $all.Count) { exit }
foreach ($e in $all) {
    $k = & $norm $e.K; $was = if ($old) { $old.items.$k } else { $null }
    if ($items.Contains($k)) { if ($e.On) { $items[$k].e = 1 }; continue }
    $items[$k] = [ordered]@{ e = [int][bool]$e.On }
    if ($old -and $e.On -and $e.Id -notin $self) {
        if (-not $was) { $e.Why = 'new'; $news += , $e } elseif (-not [int]$was.e -and -not $was.l) { $e.Why = 'back'; $news += , $e }
    }
}
if ($old) { foreach ($p in $old.items.PSObject.Properties) { if (-not $items.Contains($p.Name)) {   # remembered for 60 days, so an update that re-adds itself is not "new"
    $l = "$($p.Value.l)"; if (-not $l) { $l = $now.ToString($iso, $ci) }
    if ([datetime]::ParseExact($l, $iso, $ci) -gt $now.AddDays(-60)) { $items[$p.Name] = [ordered]@{ e = [int]$p.Value.e; l = $l } } } } }
Write-J 'watch.json' ([ordered]@{ v = 1; items = $items })
Remove-Item -LiteralPath (Join-Path $dir 'self.json'), (Join-Path $dir 'self.json.bak') -Force
if (-not $old) {
    if ($ar) { Show-Toast 'المتابعة تعمل الآن' 'سأقيس كل إقلاع، وأنبّهك إذا أضاف برنامج نفسه للإقلاع.' $false } else { Show-Toast 'Monitoring is on' 'BootLens will measure each boot and tell you when a program adds itself to startup.' $false }
    exit
}
if (-not $news.Count) { exit }
$bad = $false; $names = foreach ($e in $news) {
    $n = $e.Name; $exe = Get-Exe "$($e.Cmd)"
    if ($exe -match '\\(Temp|Tmp)\\|\\Users\\Public\\|\\Downloads\\|\$Recycle\.Bin|^\\\\' -or "$($e.Cmd)" -match '(-enc(odedcommand)?\s|-w(indowstyle)?\s+h(idden)?\b|frombase64string|downloadstring|\biex\b)') { $bad = $true }
    if ($e.Fam) { $pk = Get-AppxPackage | Where-Object { $_.PackageFamilyName -eq $e.Fam }; $m = [xml][IO.File]::ReadAllText((Join-Path $pk.InstallLocation 'AppxManifest.xml')); $dn = "$($m.Package.Properties.DisplayName)"; if ($dn -and $dn -notlike 'ms-resource:*') { $n = $dn } }
    elseif ((Test-Local $exe) -and (Test-Path -LiteralPath $exe -PathType Leaf)) { $co = "$([Diagnostics.FileVersionInfo]::GetVersionInfo($exe).CompanyName)".Trim(); if ($co) { $n = "$n ($co)" } }
    if ($n.Length -gt 70) { $n = $n.Substring(0, 70) }; $n
}
$names = @($names); $list = ($names | Select-Object -First 3) -join $(if ($ar) { '، ' } else { ', ' })
if ($names.Count -gt 3) { $list += $(if ($ar) { " و$($names.Count - 3) غيرها" } else { " and $($names.Count - 3) more" }) }
$back = -not @($news | Where-Object { $_.Why -eq 'new' }).Count
$title = if ($bad) { if ($ar) { 'انتبه: برنامج مشبوه يبدأ مع ويندوز' } else { 'Careful: something suspicious now starts with Windows' } }
elseif ($back) { if ($ar) { 'برنامج معطّل عاد للعمل مع الإقلاع' } else { 'A disabled program turned itself back on' } }
elseif ($names.Count -gt 1) { if ($ar) { "$($names.Count) برامج أضافت نفسها للإقلاع" } else { "$($names.Count) programs added themselves to startup" } }
else { if ($ar) { 'برنامج جديد أضاف نفسه للإقلاع' } else { 'A new program added itself to startup' } }
Show-Toast $title $list $true
'@
function Test-Monitor {
    if ($script:Demo) { return [bool]$script:MonOn }
    $t = Get-ScheduledTask -TaskPath $script:MonPath -TaskName $script:MonName -ErrorAction SilentlyContinue
    return [bool]($t -and "$($t.State)" -ne 'Disabled')
}
function Write-MonitorFiles {
    $ws = Join-Path $script:DataDir 'BootLens-Watch.ps1'; $txt = $script:WatchScript -replace "`r?`n", "`r`n"
    if (-not (Test-Path -LiteralPath $ws) -or [IO.File]::ReadAllText($ws) -ne $txt) { [IO.File]::WriteAllText($ws, $txt, (New-Object System.Text.UTF8Encoding($true))) }
    # اسم وأيقونة الإشعار / the name and icon shown on notifications
    $png = Join-Path $script:DataDir 'bootlens.png'; $ic = if ($script:AppIcon) { $script:AppIcon } else { New-AppIcon }
    if ($ic) { $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($ic)); $fs = [IO.File]::Create($png); try { $enc.Save($fs) } finally { $fs.Close() } }
    $k = 'HKCU:\Software\Classes\AppUserModelId\oPrelance.BootLens'; New-Item -Path $k -Force | Out-Null
    New-ItemProperty -LiteralPath $k -Name DisplayName -Value 'BootLens' -Force | Out-Null; New-ItemProperty -LiteralPath $k -Name IconUri -Value $png -Force | Out-Null
    # زر الإشعار يفتح البرنامج فقط؛ أي نص في الرابط يُهمل / the notification button only opens the app; anything written in the link is ignored
    $k = 'HKCU:\Software\Classes\bootlens'; New-Item -Path "$k\shell\open\command" -Force | Out-Null
    New-ItemProperty -LiteralPath $k -Name '(default)' -Value 'URL:BootLens' -Force | Out-Null; New-ItemProperty -LiteralPath $k -Name 'URL Protocol' -Value '' -Force | Out-Null
    New-ItemProperty -LiteralPath "$k\shell\open\command" -Name '(default)' -Value ('"{0}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}" -Tab new' -f $script:PsExe, $script:SelfPath) -Force | Out-Null
    return $ws
}
function Enable-Monitor {
    if ($script:Demo) { $script:MonOn = $true; return }
    if ($script:OtherUser) { throw (T 'mon_other') }
    Save-Settings
    $ws = Write-MonitorFiles; $u = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $act = New-ScheduledTaskAction -Execute (Join-Path ([Environment]::GetFolderPath('System')) 'conhost.exe') -Argument ('--headless "{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}"' -f $script:PsExe, $ws)
    $trg = @((New-ScheduledTaskTrigger -AtLogOn -User $u), (New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(30) -RepetitionInterval (New-TimeSpan -Minutes 30)))
    $opt = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    $pr = New-ScheduledTaskPrincipal -UserId $u -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskPath $script:MonPath -TaskName $script:MonName -Action $act -Trigger $trg -Settings $opt -Principal $pr -Description (T 'mon_task') -Force -ErrorAction Stop | Out-Null
    Start-ScheduledTask -TaskPath $script:MonPath -TaskName $script:MonName -ErrorAction SilentlyContinue   # يحفظ الوضع الحالي كمرجع / stores the current state as the baseline
    $script:MonOn = $true
}
function Disable-Monitor {
    if ($script:Demo) { $script:MonOn = $false; return }
    Unregister-ScheduledTask -TaskPath $script:MonPath -TaskName $script:MonName -Confirm:$false -ErrorAction Stop
    try { $s = New-Object -ComObject Schedule.Service; $s.Connect(); $s.GetFolder('\').DeleteFolder('BootLens', 0) } catch { }
    foreach ($k in 'HKCU:\Software\Classes\bootlens', 'HKCU:\Software\Classes\AppUserModelId\oPrelance.BootLens') { if (Test-Path -LiteralPath $k) { Remove-Item -LiteralPath $k -Recurse -Force } }
    foreach ($f in 'BootLens-Watch.ps1', 'bootlens.png', 'watch.json', 'watch.json.bak', 'self.json', 'self.json.bak') { $p = Join-Path $script:DataDir $f; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } }
    $script:MonOn = $false
}
function Set-Monitor([bool]$On) {
    if ($On -eq [bool]$script:MonOn) { return $true }
    $script:window.Cursor = [Windows.Input.Cursors]::Wait
    try {
        if ($On) { Enable-Monitor; Set-Status (T 'mon_on') } else { Disable-Monitor; Set-Status (T 'mon_off') }
        $script:Settings.MonAsked = $true; Save-Settings
        return $true
    } catch { Show-Msg ((T 'mon_fail') + "`n" + $_.Exception.Message) 'Error' | Out-Null; return $false }
    finally { $script:window.Cursor = $null; Update-MonitorStrip; Update-BootCard }
}
# ما تفعّله بنفسك من مِنظار لا يحتاج تنبيهاً / what you turn on yourself in BootLens needs no alert
function Add-SelfChange($Names) {
    if ($script:Demo -or -not $script:MonOn) { return }
    $f = Join-Path $script:DataDir 'self.json'; $j = Read-JsonFile $f
    try { Write-JsonFile $f @(@($j | Where-Object { $_ }) + @($Names) | Select-Object -Unique) } catch { }
}

# ======================================================================
#  التقارير / Reports (HTML & CSV) — بدون معلومات شخصية / without personal info
# ======================================================================
function Initialize-Privacy {
    $script:PrivacyMap = @(@(
        @($env:USERPROFILE, '%USERPROFILE%'), @($env:USERNAME, '<user>'), @($env:COMPUTERNAME, '<PC>'), @($env:USERDOMAIN, '<PC>')
    ) | Where-Object { $_[0] -and $_[0].Length -ge 2 } | ForEach-Object {
        # الأسماء القصيرة تُستبدل ككلمة كاملة فقط حتى لا تتشوه كلمات أخرى / short names: whole word only, so other words stay intact
        $p = [regex]::Escape($_[0]); if ($_[0].Length -lt 4 -or $_[0] -in 'user', 'admin', 'administrator', 'owner', 'home', 'windows', 'microsoft', 'test', 'laptop', 'desktop', 'service') { $p = '(?<![A-Za-z0-9])' + $p + '(?![A-Za-z0-9])' }
        , @($p, $_[1])
    })
}
# التقرير قد يُرسل لأحد، فنخفي اسم المستخدم والجهاز ومجلد المستخدم والمعرّفات
# Reports may be shared: hide user name, PC name, profile folder and identifiers
function Protect-Text($S) {
    $v = "$S"
    foreach ($m in $script:PrivacyMap) { $v = [regex]::Replace($v, $m[0], $m[1].Replace('$', '$$'), 'IgnoreCase') }
    $v = [regex]::Replace($v, '\b(DESKTOP|LAPTOP|WIN|PC)-[A-Z0-9]{4,15}\b', '<PC>', 'IgnoreCase')
    $v = [regex]::Replace($v, '(?<![\w%<])[A-Za-z0-9._-]{2,}\\(?=(<user>|<PC>)(\W|$))', '<PC>\')
    $v = $v.Replace('<user>\<user>', '<PC>\<user>')
    $v = [regex]::Replace($v, '(?i)\b[A-Z]:\\Users\\(?!Public\\|Default\\|All Users\\)[^\\/:*?"<>|]+', '%USERPROFILE%')
    $v = [regex]::Replace($v, 'S-1-5-21(-\d+){3,4}', 'S-1-5-21-<id>')
    $v = [regex]::Replace($v, '[\w.+-]+@[\w-]+(\.[\w-]+)+', '<email>')
    return $v
}

function Export-Report {
    Initialize-Privacy
    $H = { param($s) [System.Net.WebUtility]::HtmlEncode((Protect-Text $s)) }
    $file = Join-Path $script:ExportDir ('BootLens-Report-{0:yyyyMMdd-HHmmss}.html' -f (Get-Date))
    $acc = $script:C.Accent
    $colors = @{ suspicious = '#B91C1C;#FEE2E2'; disable = '#C2410C;#FFEDD5'; optional = '#A16207;#FEF3C7'; critical = '#15803D;#DCFCE7'; neutral = '#475569;#EEF2F6' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<!doctype html><html lang=`"$($script:LangKey)`" dir=`"ltr`"><head><meta charset=`"utf-8`"><meta name=`"viewport`" content=`"width=device-width,initial-scale=1`"><title>$(& $H (T 'rep_title'))</title><style>")
    [void]$sb.Append("body{font-family:'Segoe UI',Tahoma,sans-serif;background:#F3F5F9;color:#0F172A;margin:0;padding:28px}header{display:flex;align-items:center;gap:12px;margin-bottom:6px}.logo{width:38px;height:38px;border-radius:10px;background:$acc}h1{margin:0;font-size:24px}.meta{color:#5B6B82;margin:0 0 22px 50px}details{background:#fff;border:1px solid #E3E7EE;border-radius:14px;margin-bottom:14px;overflow:hidden}summary{padding:12px 16px;font-weight:700;cursor:pointer;font-size:15px}table{width:100%;border-collapse:collapse;font-size:13px}th,td{padding:9px 12px;border-top:1px solid #EEF1F5;text-align:left;vertical-align:top}th{color:#5B6B82;font-weight:600}td,th,summary,h1,.meta,b{unicode-bidi:plaintext}.p{direction:ltr;text-align:left;color:#64748B;font-size:11px;word-break:break-all}.off{opacity:.55}.tag{display:inline-block;font-size:11px;font-weight:600;border-radius:6px;padding:1px 6px;margin-top:3px}.mine{color:#5B21B6;background:#EDE9FE}.new{color:#075985;background:#E0F2FE}footer{color:#94A3B8;font-size:12px;margin-top:20px}</style></head><body>")
    [void]$sb.Append("<header><div class=`"logo`"></div><h1>$(& $H (T 'rep_title'))</h1></header><div class=`"meta`">$(& $H ((T 'rep_meta') -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), $script:Items.Count))</div>")
    foreach ($cat in 'suspicious', 'disable', 'optional', 'critical', 'neutral') {
        $rows = @($script:Items | Where-Object { $_.CatKey -eq $cat } | Sort-Object Kind, DisplayName)
        if (-not $rows.Count) { continue }
        $fg, $bg = $colors[$cat].Split(';')
        $open = if ($cat -eq 'neutral') { '' } else { ' open' }
        [void]$sb.Append("<details$open><summary style=`"background:$bg;color:$fg`">$(& $H $script:CatText[$cat]) ($($rows.Count))</summary><table><tr><th>$(& $H (T 'col_kind'))</th><th>$(& $H (T 'col_name'))</th><th>$(& $H (T 'col_status'))</th><th>$(& $H (T 'col_start'))</th><th>$(& $H (T 'col_pub'))</th><th>$(& $H (T 'col_why'))</th></tr>")
        foreach ($r in $rows) {
            $cls = if ($r.Active) { '' } else { ' class="off"' }
            $tags = ''
            if ($r.IsMine) { $tags += "<div class=`"tag mine`">$(& $H ((T 'mine_badge') -f $r.DisabledOn))</div> " }
            if ($r.IsNew) { $tags += "<div class=`"tag new`">$(& $H $r.NewNote)</div>" }
            [void]$sb.Append("<tr$cls><td>$(& $H $r.KindText)</td><td><b>$(& $H $r.DisplayName)</b><div class=`"p`">$(& $H $r.Path)</div>$tags</td><td>$(& $H $r.Status)</td><td>$(& $H $r.StartMode)</td><td>$(& $H $r.Publisher)</td><td>$(& $H $r.Reason)</td></tr>")
        }
        [void]$sb.Append('</table></details>')
    }
    [void]$sb.Append("<footer>BootLens $($script:Version)</footer></body></html>")
    [IO.File]::WriteAllText($file, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
    Open-Unelevated $file
    Set-Status ((T 'm_report_saved') -f $file)
}

function Export-CsvReport {
    Initialize-Privacy
    # منع حقن الصيغ في Excel (=, +, -, @) / block spreadsheet formula injection
    $safe = { param($s) $v = Protect-Text $s; if ($v -match '^[=+\-@\t\r|]') { $v = "'" + $v }; $v }
    $rows = foreach ($r in @($script:Items | Sort-Object SortOrder, Kind, DisplayName)) {
        [pscustomobject][ordered]@{
            (T 'col_cat') = & $safe $r.CatText; (T 'col_kind') = & $safe $r.KindText; (T 'col_name') = & $safe $r.DisplayName; (T 'col_id') = & $safe $r.Name
            (T 'col_status') = & $safe $r.Status; (T 'col_start') = & $safe $r.StartMode; (T 'col_pub') = & $safe $r.Publisher; (T 'col_sig') = & $safe $r.Signature
            (T 'col_impact') = & $safe $(if ($r.ImpactText) { "$($r.DelayText) — $($r.ImpactDetail)" } else { '' }); (T 'col_mem') = & $safe $r.MemoryText; (T 'col_path') = & $safe $r.Path; (T 'col_why') = & $safe $r.Reason
            (T 'view_mine') = $(if ($r.IsMine) { & $safe $r.DisabledOn } else { '' }); (T 'view_new') = $(if ($r.IsNew) { & $safe $r.NewNote } else { '' })
        }
    }
    $file = Join-Path $script:ExportDir ('BootLens-{0:yyyyMMdd-HHmmss}.csv' -f (Get-Date))
    $csv = @($rows | ConvertTo-Csv -NoTypeInformation -UseCulture)
    [IO.File]::WriteAllLines($file, [string[]]$csv, (New-Object System.Text.UTF8Encoding($true)))
    Start-Process (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('/select,"{0}"' -f $file)
    Set-Status ((T 'm_csv_saved') -f $file)
}

# ======================================================================
#  زمن الإقلاع / Boot time (Windows Diagnostics-Performance log)
# ======================================================================
function Format-Seconds([double]$S) { return ('{0} {1}' -f $S.ToString('0.0', [Globalization.CultureInfo]::InvariantCulture), (T 'sec')) }
function Format-Span([TimeSpan]$Ts) {
    if ($Ts.TotalDays -ge 1) { return (T 'span_dh') -f [int][Math]::Floor($Ts.TotalDays), $Ts.Hours }
    if ($Ts.TotalHours -ge 1) { return (T 'span_hm') -f [int][Math]::Floor($Ts.TotalHours), $Ts.Minutes }
    return (T 'span_m') -f [int][Math]::Max(1, [Math]::Floor($Ts.TotalMinutes))
}
function Get-Median($V) {
    $s = @($V | Sort-Object); if (-not $s.Count) { return 0.0 }
    $m = [int][Math]::Floor($s.Count / 2); if ($s.Count % 2) { return [double]$s[$m] }; return ([double]$s[$m - 1] + [double]$s[$m]) / 2
}
# قياسات الإقلاع: قياسات مِنظار أولاً، ثم ويندوز إذا كانت حديثة (ويندوز 11 كثيراً ما يتوقف عن القياس لأشهر)
# Boot measurements: BootLens' own first, then Windows' if recent (Windows 11 often stops measuring for months)
function Get-BootHistory {
    $own = New-Object System.Collections.Generic.List[object]; $j = Read-JsonFile $script:BootsFile
    foreach ($b in @($j)) { try { if ($b -and [double]$b.sec -gt 0) { $own.Add([pscustomobject]@{ T = [datetime]::ParseExact("$($b.t)", 'yyyy-MM-ddTHH:mm:ss', [Globalization.CultureInfo]::InvariantCulture); Sec = [double]$b.sec }) } } catch { } }
    if ($own.Count) { return [pscustomobject]@{ Src = 'own'; Pts = @($own | Sort-Object T); Reason = '' } }
    $win = New-Object System.Collections.Generic.List[object]; $why = ''
    try {
        foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 40 -ErrorAction Stop)) {
            $h = @{}; foreach ($d in ([xml]$e.ToXml()).Event.EventData.Data) { $h[$d.GetAttribute('Name')] = $d.InnerText }
            $ms = 0.0; if ($h.BootIsRebootAfterInstall -ne 'true' -and [double]::TryParse("$($h.BootTime)", [ref]$ms) -and $ms -gt 0 -and $ms -lt 3600000) { $win.Add([pscustomobject]@{ T = $e.TimeCreated; Sec = $ms / 1000 }) }
        }
    } catch { }
    $pts = @($win | Sort-Object T)
    if ($pts.Count -and $pts[-1].T -lt (Get-Date).AddDays(-14)) { $pts = @() }   # قياس قديم لا يُعرض على أنه «آخر إقلاع» / an old measurement is never shown as the "last boot"
    return [pscustomobject]@{ Src = 'win'; Pts = $pts; Reason = $(if ($script:MonOn) { T 'boot_na_wait' } else { T 'boot_na_off' }) }
}
# قبل وبعد: وسيط آخر 5 إقلاعات قبل أول تغيير ما زال قائماً، ووسيط آخر 5 بعد آخر تغيير
# Before and after: the median of the last 5 boots before the first change still in place, and of the last 5 after the latest one
function Get-BootCompare($Pts, $Changes) {
    $r = [pscustomobject]@{ State = 'nochange'; Before = 0.0; After = 0.0; NB = 0; NA = 0; Diff = 0.0; Pct = 0; First = $null }
    $all = @($Changes); if (-not $all.Count -or -not @($Pts).Count) { return $r }
    # ما غيّرته قبل أول قياس لا يمكن مقارنته، ولا يجوز أن يمنع مقارنة ما بعده / changes from before the first measurement can't be compared, and must not block later ones
    $start = $Pts[0].T; $ch = @($all | Where-Object { $_ -gt $start } | Sort-Object)
    if (-not $ch.Count) { $r.State = 'nobefore'; return $r }
    $r.First = $ch[0]
    $b = @($Pts | Where-Object { $_.T -lt $ch[0] } | Select-Object -Last 5); $a = @($Pts | Where-Object { $_.T -gt $ch[-1] } | Select-Object -Last 5)
    if (-not $a.Count) { $a = @($Pts | Where-Object { $_.T -gt $ch[0] } | Select-Object -Last 5) }
    $r.NB = $b.Count; $r.NA = $a.Count
    if (-not $b.Count) { $r.State = 'nobefore'; return $r }
    if (-not $a.Count) { $r.State = 'wait'; return $r }
    $r.Before = Get-Median $b.Sec; $r.After = Get-Median $a.Sec; $r.Diff = $r.Before - $r.After
    $r.Pct = [int][Math]::Round([Math]::Abs($r.Diff) / $r.Before * 100)
    $r.State = if ([Math]::Abs($r.Diff) -lt 1 -or $r.Pct -lt 5) { 'same' } elseif ($r.Diff -gt 0) { 'faster' } else { 'slower' }
    return $r
}
function Get-BootInfo {
    $r = [pscustomobject]@{ Last = $null; Avg = $null; PrevAvg = $null; Count = 0; Up = $null; Reason = ''; Src = 'own'; Pts = @(); Cmp = $null }
    if ($script:Demo) {
        $d = (Get-Date).Date.AddHours(8.2); $i = 0; $v = 43.6, 41.2, 44.9, 42.1, 40.8, 42.7, 33.4, 32.6, 30.9, 31.8
        $h = [pscustomobject]@{ Src = 'own'; Reason = ''; Pts = @($v | ForEach-Object { [pscustomobject]@{ T = $d.AddDays($i - 9); Sec = $_ }; $i++ }) }; $changes = @($d.AddDays(-4).AddHours(10))
        $r.Up = New-TimeSpan -Hours 2 -Minutes 14
    } else {
        try { $r.Up = (Get-Date) - (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime } catch { }
        $h = Get-BootHistory
        $changes = @(foreach ($m in (Read-Mine).Values) { try { [datetime]::ParseExact("$($m.Time)", 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture) } catch { } })
    }
    $r.Src = $h.Src; $r.Pts = @($h.Pts); $r.Reason = $h.Reason
    if ($r.Pts.Count) {
        $last = @($r.Pts | Select-Object -Last 5); $r.Last = $r.Pts[-1].Sec; $r.Count = $last.Count; $r.Avg = ($last.Sec | Measure-Object -Average).Average
        if ($r.Pts.Count -ge 3) { $r.PrevAvg = ($r.Pts.Sec | Select-Object -SkipLast 1 | Select-Object -Last 5 | Measure-Object -Average).Average }
    }
    $r.Cmp = Get-BootCompare $r.Pts $changes
    return $r
}

# ======================================================================
#  بيانات تجريبية / Demo data (for screenshots and trying the app safely)
# ======================================================================
function New-DemoItems {
    $list = New-Object System.Collections.Generic.List[BlItem]
    $u = 'C:\Users\User'
    # kind | name | display | command | publisher | start | status | memory MB | flags
    $rows = @(
        'service|DiagTrack|Connected User Experiences and Telemetry|C:\Windows\System32\svchost.exe -k utcsvc -p|Microsoft Windows|Auto|Running|21|'
        'service|XblAuthManager|Xbox Live Auth Manager|C:\Windows\system32\svchost.exe -k netsvcs -p|Microsoft Windows|Manual|Stopped|0|mine'
        'service|RemoteRegistry|Remote Registry|C:\Windows\system32\svchost.exe -k localService -p|Microsoft Windows|Disabled|Stopped|0|mine'
        'service|AdobeARMservice|Adobe Acrobat Update Service|"C:\Program Files (x86)\Common Files\Adobe\ARM\1.0\armsvc.exe"|Adobe Inc.|Auto|Running|3|'
        'service|Spooler|Print Spooler|C:\Windows\System32\spoolsv.exe|Microsoft Windows|Auto|Running|9|'
        'service|WSearch|Windows Search|C:\Windows\system32\SearchIndexer.exe /Embedding|Microsoft Windows|DelayedAuto|Running|34|'
        'service|SysMain|SysMain|C:\Windows\system32\svchost.exe -k LocalSystemNetworkRestricted -p|Microsoft Windows|Auto|Running|18|'
        'service|bthserv|Bluetooth Support Service|C:\Windows\system32\svchost.exe -k LocalService -p|Microsoft Windows|Manual|Running|4|'
        'service|NVDisplay.ContainerLocalSystem|NVIDIA Display Container LS|"C:\Program Files\NVIDIA Corporation\Display.NvContainer\NVDisplay.Container.exe" -s NVDisplay.ContainerLocalSystem|NVIDIA Corporation|Auto|Running|42|'
        'service|Steam Client Service|Steam Client Service|"C:\Program Files (x86)\Common Files\Steam\steamservice.exe" /RunAsService|Valve Corporation|Manual|Stopped|0|'
        'service|edgeupdate|Microsoft Edge Update Service (edgeupdate)|"C:\Program Files (x86)\Microsoft\EdgeUpdate\MicrosoftEdgeUpdate.exe" /svc|Microsoft Corporation|DelayedAuto|Stopped|0|'
        'service|GoogleChromeElevationService|Google Chrome Elevation Service|"C:\Program Files\Google\Chrome\Application\131.0.6778.86\elevation_service.exe"|Google LLC|Manual|Stopped|0|'
        'service|WinDefend|Microsoft Defender Antivirus Service|"C:\ProgramData\Microsoft\Windows Defender\Platform\4.18.24090\MsMpEng.exe"|Microsoft Corporation|Auto|Running|212|'
        'service|AudioSrv|Windows Audio|C:\Windows\System32\svchost.exe -k LocalServiceNetworkRestricted -p|Microsoft Windows|Auto|Running|11|'
        'service|Dhcp|DHCP Client|C:\Windows\system32\svchost.exe -k LocalServiceNetworkRestricted -p|Microsoft Windows|Auto|Running|6|'
        'service|wuauserv|Windows Update|C:\Windows\system32\svchost.exe -k netsvcs -p|Microsoft Windows|Manual|Running|25|'
        'service|FontCache|Windows Font Cache Service|C:\Windows\system32\svchost.exe -k LocalService -p|Microsoft Windows|Auto|Running|5|'
        "startup|Discord|Discord|$u\AppData\Local\Discord\Update.exe --processStart Discord.exe|Discord Inc.|Enabled|Running|148|"
        "startup|Spotify|Spotify|$u\AppData\Roaming\Spotify\Spotify.exe --autostart --minimized|Spotify AB|Enabled|Running|196|"
        'startup|Steam|Steam|"C:\Program Files (x86)\Steam\steam.exe" -silent|Valve Corporation|Disabled|Stopped|0|mine'
        'startup|MicrosoftEdgeAutoLaunch|MicrosoftEdgeAutoLaunch|"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" --no-startup-window --win-session-start|Microsoft Corporation|Enabled|Stopped|0|'
        "startup|OneDrive|OneDrive|`"$u\AppData\Local\Microsoft\OneDrive\OneDrive.exe`" /background|Microsoft Corporation|Enabled|Running|64|"
        'startup|5319275A.WhatsAppDesktop_cv1g1gvanyjgm!WhatsAppStartup|WhatsApp|"C:\Program Files\WindowsApps\WhatsApp\WhatsApp.exe"|WhatsApp Inc.|Enabled|Running|131|store'
        'startup|SecurityHealth|SecurityHealth|C:\Windows\system32\SecurityHealthSystray.exe|Microsoft Corporation|Enabled|Running|2|'
        'startup|RtkAudUService|RtkAudUService|"C:\Program Files\Realtek\Audio\RtkAudUService64.exe" -background|Realtek Semiconductor|Enabled|Running|7|'
        'startup|SyncHelper|SyncHelper|powershell.exe -w hidden -enc SQBFAFgAIAAoAE4AZQB3AC0ATwBiAGoAZQBjAHQA||Enabled|Stopped|0|new,unsigned'
        "startup|svchost32|svchost32|$u\AppData\Local\Temp\svchost32.exe||Enabled|Running|12|new,unsigned"
        'startup|OldToolTray|OldToolTray|"C:\Program Files\OldTool\tray.exe"||Enabled|Stopped|0|missing'
        'task|\Microsoft\Windows\Customer Experience Improvement Program\Consolidator|Consolidator|%windir%\system32\wsqmcons.exe|Microsoft Corporation|Enabled|Ready|0|'
        'task|\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser|Microsoft Compatibility Appraiser|%windir%\system32\compattelrunner.exe|Microsoft Corporation|Enabled|Ready|0|'
        'task|\Adobe Acrobat Update Task|Adobe Acrobat Update Task|"C:\Program Files (x86)\Common Files\Adobe\ARM\1.0\AdobeARM.exe"|Adobe Inc.|Enabled|Ready|0|changed'
        'task|\GoogleUpdaterTaskSystem|GoogleUpdaterTaskSystem|"C:\Program Files (x86)\Google\GoogleUpdater\updater.exe" --wake --system|Google LLC|Enabled|Ready|0|'
    )
    foreach ($row in $rows) {
        $f = $row.Split('|'); $flags = $f[8].Split(',')
        $it = New-Object BlItem
        $it.Kind = $f[0]; $it.KindText = $script:KindText[$f[0]]; $it.Name = $f[1]; $it.DisplayName = $f[2]
        $it.CommandLine = $f[3]; $it.Path = Get-ExePath $f[3]
        $missing = 'missing' -in $flags; $unsigned = 'unsigned' -in $flags
        $fi = [pscustomobject]@{ Exists = -not $missing; Company = $f[4]; Desc = ''; Sig = ''; Signer = ''; SigOk = (-not $unsigned -and -not $missing); SigChecked = $true }
        $fi.Sig = if ($missing) { '' } elseif ($unsigned) { T 'sig_none' } else { "$(T 'sig_ok') ($($f[4]))" }
        $it.IsWindows = ("$($it.Path)" -like 'C:\Windows\*') -and ($f[4] -like 'Microsoft*')
        $it.Publisher = if ($it.IsWindows -and $f[0] -eq 'service') { 'Microsoft Windows' } elseif ($f[4]) { $f[4] } else { T 'unknown' }
        $it.Signature = if ($it.IsWindows -and $f[0] -eq 'service') { T 'sig_windows' } elseif ($missing) { T 'file_missing' } else { $fi.Sig }
        switch ($f[0]) {
            'service' {
                $it.Location = T 'loc_services'
                Set-ServiceState $it ([pscustomobject]@{ StartMode = $(if ($f[5] -eq 'DelayedAuto') { 'Auto' } else { $f[5] }); DelayedAutoStart = ($f[5] -eq 'DelayedAuto'); State = $f[6] })
            }
            'startup' {
                $it.Location = if ($f[3] -like "$u*" -or $f[1] -eq 'SyncHelper') { T 'loc_hkcu' } else { T 'loc_hklm' }
                $it.ValueName = $f[1]; $it.ApprovedKey = $script:ApprovedKeys[0]
                if ('store' -in $flags) { $it.KindText = T 'k_store'; $it.Location = T 'loc_store'; $it.Signature = T 'sig_store'; $it.ValueName = 'State'; $it.ApprovedKey = $script:StoreRoot + '\' + $f[1].Replace('!', '\') }
                Set-StartupState $it ($f[5] -eq 'Enabled')
                $it.RawStatus = $f[6]; $it.Status = if ($f[6] -eq 'Running') { T 'su_running' } else { T 'su_notrunning' }
            }
            'task' {
                $tp = Split-Path $f[1]; if (-not $tp.EndsWith('\')) { $tp += '\' }
                $it.TaskPath = $tp; $it.TaskName = $f[2]; $it.Location = (T 'loc_task') + $tp
                $it.Active = $true; $it.RawStartMode = 'Enabled'; $it.RawStatus = $f[6]; $it.Status = T 't_ready'; $it.StartMode = T 'tr_daily'
            }
        }
        $it.MemoryMB = [double]$f[7]; $it.MemoryText = Format-Mem $it.MemoryMB
        Resolve-Category $it $fi
        if ('mine' -in $flags) { $it.IsMine = $true; $it.DisabledOn = (Get-Date).AddDays(-3).ToString('yyyy-MM-dd') + ' 21:40' }
        if ('new' -in $flags) { $it.IsNew = $true; $it.NewSince = (Get-Date).AddHours(-5).ToString('yyyy-MM-dd HH:mm'); $it.NewNote = (T 'new_note') -f $it.NewSince }
        if ('changed' -in $flags) { $it.IsNew = $true; $it.IsChanged = $true; $it.NewSince = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd HH:mm'); $it.NewNote = (T 'changed_note') -f $it.NewSince }
        $list.Add($it)
    }
    $script:FirstScan = $false
    $cost = @{ Discord = 6.4, 212, 3.6; Spotify = 9.7, 436, 5.2; OneDrive = 1.6, 48, 1.2; WhatsApp = 2.1, 95, 1.9; RtkAudUService = 0.2, 6, 0.2; svchost32 = 0.9, 14, 0.8; NVIDIA = 1.1, 60, 0.9; 'Adobe Acrobat Update Service' = 0.1, 2, 0.05 }; $script:BootReady = 31.8
    foreach ($it in $list) { foreach ($k in $cost.Keys) { if ($it.Active -and $it.DisplayName.StartsWith($k)) { Set-ItemImpact $it $cost[$k][0] $cost[$k][1] $cost[$k][2] 4 } } }
    $script:ImpactWhen = (Get-Date).ToString('yyyy-MM-dd') + ' 08:12'
    return , $list
}


# ======================================================================
#  وضع الفحص النصي / Text scan
# ======================================================================
if ($ScanOnly) {
    Initialize-Language; Initialize-Rules
    $items = Invoke-Scan
    "===== Summary ====="
    $items | Group-Object CatKey | ForEach-Object { '{0,-11} {1,4}   (active: {2})' -f $_.Name, $_.Count, @($_.Group | Where-Object Active).Count }
    $items | Group-Object Kind | ForEach-Object { '{0,-11} {1,4}' -f $_.Name, $_.Count }
    "mine: " + @($items | Where-Object IsMine).Count
    "`n===== Non-neutral ====="
    $items | Where-Object { $_.CatKey -ne 'neutral' } | Sort-Object SortOrder, Kind, DisplayName | ForEach-Object {
        '[{0}] {1} | {2} | {3} | {4} | {5} | {6}' -f $_.CatKey, $_.KindText, $_.DisplayName, $_.Status, $_.StartMode, $_.Publisher, $_.Reason
    }
    return
}

# ======================================================================
#  القوالب المشتركة / Shared XAML resources (Fluent-style)
#  {{TFLOW}}/{{TALIGN}}: اتجاه النص فقط؛ التخطيط ثابت من اليسار لليمين / text direction only — the layout always stays left-to-right
# ======================================================================
$script:XamlResources = @'
    <Style x:Key="Ico" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe Fluent Icons, Segoe MDL2 Assets"/>
      <Setter Property="FlowDirection" Value="LeftToRight"/><Setter Property="TextAlignment" Value="Center"/>
      <Setter Property="VerticalAlignment" Value="Center"/><Setter Property="FontSize" Value="14"/>
    </Style>
    <!-- أيقونة العنصر: أيقونة البرنامج الحقيقية، أو شعار ويندوز لعناصر النظام، أو رمز النوع / item icon: the program's own icon, the Windows logo for system items, or a kind glyph -->
    <DataTemplate x:Key="ItemIcon">
      <Border Width="30" Height="30" CornerRadius="8" Background="{{C:Surface2}}" ToolTip="{Binding KindText}">
        <Grid>
          <TextBlock x:Name="ki" Style="{StaticResource Ico}" FontSize="14" Foreground="{{C:Muted}}" Text="&#xE9F5;"/>
          <Image x:Name="img" Source="{Binding Icon}" Width="20" Height="20" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality" Visibility="Collapsed"/>
          <Grid x:Name="win" Width="14" Height="14" Visibility="Collapsed">
            <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="1.4"/><ColumnDefinition/></Grid.ColumnDefinitions>
            <Grid.RowDefinitions><RowDefinition/><RowDefinition Height="1.4"/><RowDefinition/></Grid.RowDefinitions>
            <Rectangle Fill="#0078D4" RadiusX="0.6" RadiusY="0.6"/>
            <Rectangle Grid.Column="2" Fill="#0078D4" RadiusX="0.6" RadiusY="0.6"/>
            <Rectangle Grid.Row="2" Fill="#0078D4" RadiusX="0.6" RadiusY="0.6"/>
            <Rectangle Grid.Row="2" Grid.Column="2" Fill="#0078D4" RadiusX="0.6" RadiusY="0.6"/>
          </Grid>
        </Grid>
      </Border>
      <DataTemplate.Triggers>
        <DataTrigger Binding="{Binding Kind}" Value="startup"><Setter TargetName="ki" Property="Text" Value="&#xE945;"/></DataTrigger>
        <DataTrigger Binding="{Binding Kind}" Value="task"><Setter TargetName="ki" Property="Text" Value="&#xE823;"/></DataTrigger>
        <DataTrigger Binding="{Binding HasIcon}" Value="True"><Setter TargetName="img" Property="Visibility" Value="Visible"/><Setter TargetName="ki" Property="Visibility" Value="Collapsed"/></DataTrigger>
        <DataTrigger Binding="{Binding IsWindows}" Value="True"><Setter TargetName="win" Property="Visibility" Value="Visible"/><Setter TargetName="ki" Property="Visibility" Value="Collapsed"/><Setter TargetName="img" Property="Visibility" Value="Collapsed"/></DataTrigger>
      </DataTemplate.Triggers>
    </DataTemplate>
    <Style TargetType="TextBlock"><Setter Property="FlowDirection" Value="{{TFLOW}}"/><Setter Property="TextAlignment" Value="{{TALIGN}}"/></Style>
    <Style x:Key="CellText" TargetType="TextBlock">
      <Setter Property="FlowDirection" Value="{{TFLOW}}"/><Setter Property="TextAlignment" Value="{{TALIGN}}"/><Setter Property="TextTrimming" Value="CharacterEllipsis"/>
    </Style>
    <Style x:Key="CellLtr" TargetType="TextBlock"><Setter Property="FlowDirection" Value="LeftToRight"/><Setter Property="TextAlignment" Value="Left"/><Setter Property="TextTrimming" Value="CharacterEllipsis"/></Style>
    <Style x:Key="CellNum" TargetType="TextBlock"><Setter Property="FlowDirection" Value="LeftToRight"/><Setter Property="TextAlignment" Value="Right"/><Setter Property="Foreground" Value="{{C:Muted}}"/></Style>

    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Background" Value="{{C:Surface}}"/><Setter Property="Foreground" Value="{{C:Text}}"/><Setter Property="BorderBrush" Value="{{C:Border2}}"/>
      <Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="12,7"/><Setter Property="Margin" Value="3"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Tag" Value="{{C:Hover}}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8"/>
              <Border x:Name="hov" Background="{TemplateBinding Tag}" CornerRadius="7" Margin="1" Opacity="0"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center" FlowDirection="{{TFLOW}}"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="hov" Property="Opacity" Value="1"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="hov" Property="Opacity" Value="0.55"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{{C:Accent}}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="BtnPrimary" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="{{C:Accent}}"/><Setter Property="Foreground" Value="{{C:OnAccent}}"/><Setter Property="BorderBrush" Value="{{C:Accent}}"/><Setter Property="Tag" Value="{{C:AccentHover}}"/>
    </Style>
    <Style x:Key="BtnDanger" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="{{C:Danger}}"/><Setter Property="Foreground" Value="White"/><Setter Property="BorderBrush" Value="{{C:Danger}}"/><Setter Property="Tag" Value="{{C:DangerHover}}"/>
    </Style>
    <Style x:Key="BtnGood" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="{{C:Good}}"/><Setter Property="Foreground" Value="White"/><Setter Property="BorderBrush" Value="{{C:Good}}"/><Setter Property="Tag" Value="{{C:GoodHover}}"/>
    </Style>
    <Style x:Key="BtnMine" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="{{C:Mine}}"/><Setter Property="Foreground" Value="White"/><Setter Property="BorderBrush" Value="{{C:Mine}}"/><Setter Property="Tag" Value="{{C:MineHover}}"/>
    </Style>
    <Style x:Key="BtnGhost" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="Transparent"/><Setter Property="BorderBrush" Value="Transparent"/><Setter Property="Foreground" Value="{{C:Text}}"/>
    </Style>

    <Style x:Key="SegHost" TargetType="Border">
      <Setter Property="Background" Value="{{C:Surface2}}"/><Setter Property="BorderBrush" Value="{{C:Border}}"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="9"/><Setter Property="Padding" Value="3"/><Setter Property="Margin" Value="3"/>
    </Style>
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{{C:Muted}}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/><Setter Property="Padding" Value="12,5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="7" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" FlowDirection="{{TFLOW}}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{{C:Text}}"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{{C:SegOn}}"/><Setter TargetName="bd" Property="BorderBrush" Value="{{C:Border}}"/>
                <Setter Property="Foreground" Value="{{C:AccentText}}"/>
              </Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{{C:Accent}}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Swatch" TargetType="RadioButton">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid Width="34" Height="34" Background="Transparent">
              <Ellipse x:Name="ring" Stroke="Transparent" StrokeThickness="2"/>
              <Ellipse Margin="5" Fill="{TemplateBinding Background}"/>
              <TextBlock x:Name="chk" Style="{StaticResource Ico}" Text="&#xE73E;" Foreground="White" FontSize="12" HorizontalAlignment="Center" Visibility="Collapsed"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ring" Property="Stroke" Value="{{C:Border2}}"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="ring" Property="Stroke" Value="{Binding Background, RelativeSource={RelativeSource TemplatedParent}}"/>
                <Setter TargetName="chk" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Foreground" Value="{{C:Text}}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="BorderBrush" Value="{{C:Accent}}"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Margin" Value="10,3"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Grid Width="38" Height="20" VerticalAlignment="Center">
                <Border x:Name="track" CornerRadius="10" Background="{{C:Surface2}}" BorderBrush="{{C:Border2}}" BorderThickness="1"/>
                <Ellipse x:Name="knob" Width="12" Height="12" Fill="{{C:Muted}}" HorizontalAlignment="Left" Margin="4,0,0,0"/>
              </Grid>
              <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center" FlowDirection="{{TFLOW}}"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="track" Property="BorderBrush" Value="{{C:Subtle}}"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="track" Property="BorderBrush" Value="{{C:Accent}}"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="track" Property="Background" Value="{Binding BorderBrush, RelativeSource={RelativeSource TemplatedParent}}"/>
                <Setter TargetName="track" Property="BorderBrush" Value="{Binding BorderBrush, RelativeSource={RelativeSource TemplatedParent}}"/>
                <Setter TargetName="knob" Property="Fill" Value="White"/><Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/>
                <Setter TargetName="knob" Property="Margin" Value="0,0,3,0"/><Setter TargetName="knob" Property="Width" Value="14"/><Setter TargetName="knob" Property="Height" Value="14"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/><Setter Property="Foreground" Value="{{C:Text}}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="box" Width="18" Height="18" CornerRadius="5" Background="{{C:Surface}}" BorderBrush="{{C:Border2}}" BorderThickness="1.5" VerticalAlignment="Center">
                <TextBlock x:Name="mark" Style="{StaticResource Ico}" Text="&#xE73E;" FontSize="11" Foreground="White" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter x:Name="cp" Margin="8,0,0,0" VerticalAlignment="Center" FlowDirection="{{TFLOW}}"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="Content" Value="{x:Null}"><Setter TargetName="cp" Property="Margin" Value="0"/></Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="{{C:Accent}}"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="{{C:Accent}}"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="box" Property="Background" Value="{{C:Accent}}"/><Setter TargetName="box" Property="BorderBrush" Value="{{C:Accent}}"/>
                <Setter TargetName="mark" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{{C:Surface2}}"/><Setter Property="Foreground" Value="{{C:Text}}"/><Setter Property="BorderBrush" Value="{{C:Border2}}"/>
      <Setter Property="CaretBrush" Value="{{C:Text}}"/><Setter Property="SelectionBrush" Value="{{C:Accent}}"/>
    </Style>
    <Style x:Key="SearchBox" TargetType="TextBox">
      <Setter Property="Foreground" Value="{{C:Text}}"/><Setter Property="CaretBrush" Value="{{C:Text}}"/><Setter Property="SelectionBrush" Value="{{C:Accent}}"/>
      <Setter Property="FontSize" Value="13"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="bd" Background="{{C:Surface2}}" BorderBrush="{{C:Border2}}" BorderThickness="1" CornerRadius="8" Height="34">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="32"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock Style="{StaticResource Ico}" Text="&#xE721;" FontSize="13" Foreground="{{C:Muted}}" HorizontalAlignment="Center"/>
                <TextBlock x:Name="ph" Grid.Column="1" Text="{TemplateBinding Tag}" Foreground="{{C:Subtle}}" VerticalAlignment="Center" HorizontalAlignment="Left"
                           IsHitTestVisible="False" Visibility="Collapsed" Margin="2,0,8,0" FlowDirection="{{TFLOW}}" TextTrimming="CharacterEllipsis"/>
                <ScrollViewer x:Name="PART_ContentHost" Grid.Column="1" VerticalAlignment="Center" Margin="0,0,8,0"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="Text" Value=""><Setter TargetName="ph" Property="Visibility" Value="Visible"/></Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{{C:Subtle}}"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{{C:Accent}}"/><Setter TargetName="bd" Property="Background" Value="{{C:Surface}}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ToolTip">
      <Setter Property="Foreground" Value="{{C:Text}}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToolTip">
            <Border Background="{{C:Surface}}" BorderBrush="{{C:Border2}}" BorderThickness="1" CornerRadius="8" Padding="10,7" MaxWidth="380">
              <ContentPresenter FlowDirection="{{TFLOW}}">
                <ContentPresenter.Resources><Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style></ContentPresenter.Resources>
              </ContentPresenter>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Foreground" Value="{{C:Text}}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ContextMenu">
            <Border Background="{{C:Surface}}" BorderBrush="{{C:Border2}}" BorderThickness="1" CornerRadius="10" Padding="5">
              <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Cycle"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{{C:Text}}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="MenuItem">
            <Border x:Name="bd" Background="Transparent" CornerRadius="6" Padding="10,7" MinWidth="230">
              <StackPanel Orientation="Horizontal">
                <ContentPresenter ContentSource="Icon" Width="18" VerticalAlignment="Center" Margin="0,0,10,0"/>
                <ContentPresenter ContentSource="Header" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="bd" Property="Background" Value="{{C:Hover}}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="MenuSep" TargetType="Separator">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Separator"><Border Height="1" Background="{{C:Divider}}" Margin="6,4"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="6"/><Setter Property="Foreground" Value="{{C:Accent}}"/><Setter Property="Background" Value="{{C:Surface2}}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" CornerRadius="3" Background="{TemplateBinding Background}"/>
              <Border x:Name="PART_Indicator" CornerRadius="3" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/><Setter Property="Width" Value="10"/><Setter Property="MinWidth" Value="10"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="{TemplateBinding Background}">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.DecreaseRepeatButton><RepeatButton Command="ScrollBar.PageUpCommand" Opacity="0" Focusable="False"/></Track.DecreaseRepeatButton>
                <Track.IncreaseRepeatButton><RepeatButton Command="ScrollBar.PageDownCommand" Opacity="0" Focusable="False"/></Track.IncreaseRepeatButton>
                <Track.Thumb><Thumb MinHeight="36"><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="4" Background="{{C:Thumb}}" Margin="2"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/><Setter Property="MinWidth" Value="0"/><Setter Property="Height" Value="10"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Grid Background="{TemplateBinding Background}">
                  <Track x:Name="PART_Track" IsDirectionReversed="False">
                    <Track.DecreaseRepeatButton><RepeatButton Command="ScrollBar.PageLeftCommand" Opacity="0" Focusable="False"/></Track.DecreaseRepeatButton>
                    <Track.IncreaseRepeatButton><RepeatButton Command="ScrollBar.PageRightCommand" Opacity="0" Focusable="False"/></Track.IncreaseRepeatButton>
                    <Track.Thumb><Thumb MinWidth="36"><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="4" Background="{{C:Thumb}}" Margin="2"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
                  </Track>
                </Grid>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="Panel" TargetType="Border">
      <Setter Property="Background" Value="{{C:Surface}}"/><Setter Property="BorderBrush" Value="{{C:Border}}"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="12"/><Setter Property="Padding" Value="16,14"/><Setter Property="Margin" Value="0,0,0,12"/>
    </Style>
'@

# الشعار: عدسة + رمز التشغيل / logo: a lens with a power symbol inside
# لونه ثابت (أزرق مِنظار الأصلي) ولا يتبع لون التمييز / its colour is fixed (BootLens' original blue) and does not follow the accent
function Get-LogoXaml([int]$Size) {
    return @"
<Viewbox Width="$Size" Height="$Size" xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">
  <Grid Width="40" Height="40">
    <Border CornerRadius="11">
      <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#5C8AF0" Offset="0"/><GradientStop Color="#1C4AB0" Offset="1"/></LinearGradientBrush></Border.Background>
    </Border>
    <Path Stroke="White" StrokeThickness="2.6"><Path.Data><EllipseGeometry Center="17.5,17.5" RadiusX="8.6" RadiusY="8.6"/></Path.Data></Path>
    <Path Stroke="White" StrokeThickness="3.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M 24,24 L 30.6,30.6"/>
    <Path Stroke="White" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M 14.6,14.6 A 4.2,4.2 0 1 0 20.4,14.6"/>
    <Path Stroke="White" StrokeThickness="1.8" StrokeStartLineCap="Round" Data="M 17.5,12 L 17.5,16.6"/>
  </Grid>
</Viewbox>
"@
}
function Get-SwatchXaml {
    $sb = New-Object System.Text.StringBuilder
    foreach ($k in $script:Accents.Keys) {
        [void]$sb.Append(('<RadioButton x:Name="acc_{0}" Style="{{StaticResource Swatch}}" GroupName="acc" Background="{1}" ToolTip="{{{{T:acc_{0}}}}}"/>' -f $k, $script:Accents[$k]))
    }
    return $sb.ToString()
}


# ======================================================================
#  النافذة الرئيسية / Main window
# ======================================================================
$script:Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="{{T:win_title}}" Width="1440" Height="920" MinWidth="980" MinHeight="600"
        WindowStartupLocation="CenterScreen" FlowDirection="{{FLOW}}" FontFamily="Segoe UI" FontSize="13"
        Background="{{C:Bg}}" Foreground="{{C:Text}}" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <Window.Resources>
{{RES}}
    <Style x:Key="Card" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="6"/><Setter Property="Background" Value="{{C:Surface}}"/><Setter Property="BorderBrush" Value="{{C:Border}}"/><Setter Property="Foreground" Value="{{C:Text}}"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border x:Name="sh" CornerRadius="13" Background="{{C:Surface}}" Opacity="0.5">
                <Border.Effect><DropShadowEffect BlurRadius="18" ShadowDepth="3" Direction="270" Opacity="{{C:ShadowOp}}" Color="{{C:Shadow}}"/></Border.Effect>
              </Border>
              <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1.5" CornerRadius="13" Padding="12,9">
                <ContentPresenter HorizontalAlignment="Stretch"/>
              </Border>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="sh" Property="Opacity" Value="1"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{{C:Accent}}"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="{{C:Hover}}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{{C:Muted}}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/><Setter Property="Margin" Value="0,1"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid>
              <Border x:Name="bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="8" Padding="9,7"><ContentPresenter VerticalAlignment="Center"/></Border>
              <Border x:Name="bar" Width="3" CornerRadius="2" Margin="0,9" HorizontalAlignment="Left" Background="{{C:Accent}}" Visibility="Collapsed"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{{C:Hover}}"/><Setter Property="Foreground" Value="{{C:Text}}"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{{C:AccentSoft}}"/><Setter Property="Foreground" Value="{{C:AccentText}}"/>
                <Setter TargetName="bar" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{{C:Accent}}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="NavBtn" TargetType="Button">
      <Setter Property="Foreground" Value="{{C:Muted}}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/><Setter Property="Margin" Value="0,1"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="8" Padding="9,7"><ContentPresenter VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{{C:Accent}}"/></Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{{C:Hover}}"/><Setter Property="Foreground" Value="{{C:Text}}"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="{{C:AccentSoft}}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="NavHead" TargetType="TextBlock">
      <Setter Property="FontSize" Value="11"/><Setter Property="FontWeight" Value="Bold"/><Setter Property="Foreground" Value="{{C:Subtle}}"/>
      <Setter Property="Margin" Value="10,18,10,6"/><Setter Property="FlowDirection" Value="{{TFLOW}}"/><Setter Property="TextAlignment" Value="{{TALIGN}}"/>
    </Style>
    <Style x:Key="Badge" TargetType="Border">
      <Setter Property="Background" Value="{{C:Surface2}}"/><Setter Property="CornerRadius" Value="9"/><Setter Property="Padding" Value="7,1"/><Setter Property="MinWidth" Value="26"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="Grip" TargetType="Thumb">
      <Setter Property="Cursor" Value="SizeWE"/><Setter Property="Width" Value="6"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Lbl" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{{C:Muted}}"/><Setter Property="Margin" Value="0,2,12,2"/><Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="FlowDirection" Value="{{TFLOW}}"/><Setter Property="TextAlignment" Value="{{TALIGN}}"/>
    </Style>
    <Style x:Key="Val" TargetType="TextBox">
      <Setter Property="IsReadOnly" Value="True"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Background" Value="Transparent"/>
      <Setter Property="FlowDirection" Value="LeftToRight"/><Setter Property="TextWrapping" Value="NoWrap"/><Setter Property="Margin" Value="0,2"/>
      <Setter Property="Foreground" Value="{{C:Text}}"/><Setter Property="FontFamily" Value="Cascadia Mono, Consolas, Segoe UI"/><Setter Property="FontSize" Value="12"/>
    </Style>
    <Style x:Key="ValText" TargetType="TextBox" BasedOn="{StaticResource Val}">
      <Setter Property="FlowDirection" Value="{{TFLOW}}"/><Setter Property="TextAlignment" Value="{{TALIGN}}"/><Setter Property="FontFamily" Value="Segoe UI"/><Setter Property="FontSize" Value="13"/>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition x:Name="colSide" Width="238"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

    <!-- ===================== Sidebar ===================== -->
    <Border Grid.Column="0" Background="{{C:Sidebar}}" BorderBrush="{{C:Border}}" BorderThickness="0,0,1,0">
      <DockPanel Margin="12,18,12,12">
        <StackPanel DockPanel.Dock="Bottom">
          <Border Height="1" Background="{{C:Divider}}" Margin="6,8,6,8"/>
          <Button x:Name="btnSettings" Style="{StaticResource NavBtn}">
            <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE713;" Width="20" Margin="0,0,10,0"/><TextBlock Text="{{T:settings}}"/></StackPanel>
          </Button>
          <Button x:Name="btnAbout" Style="{StaticResource NavBtn}">
            <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE946;" Width="20" Margin="0,0,10,0"/><TextBlock Text="{{T:about}}"/></StackPanel>
          </Button>
          <Border CornerRadius="8" Background="{{C:Surface2}}" Padding="10,7" Margin="0,8,0,0">
            <StackPanel Orientation="Horizontal">
              <TextBlock x:Name="modeIcon" Style="{StaticResource Ico}" Text="&#xE7EF;" Foreground="{{C:Good}}" Margin="0,0,9,0" FontSize="13"/>
              <TextBlock x:Name="modeText" FontSize="12" Foreground="{{C:Muted}}" FontWeight="SemiBold"/>
            </StackPanel>
          </Border>
        </StackPanel>

        <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
          <StackPanel>
            <TextBlock Style="{StaticResource NavHead}" Text="{{T:nav_views}}" Margin="10,4,10,6"/>
            <RadioButton x:Name="tabAll" Style="{StaticResource Nav}" GroupName="view" IsChecked="True">
              <DockPanel>
                <TextBlock DockPanel.Dock="Left" Style="{StaticResource Ico}" Text="&#xE8FD;" Width="20" Margin="0,0,10,0"/>
                <Border DockPanel.Dock="Right" Style="{StaticResource Badge}"><TextBlock x:Name="cntAll" Text="0" FontSize="11.5" FlowDirection="LeftToRight" TextAlignment="Center" Foreground="{{C:Muted}}"/></Border>
                <TextBlock Text="{{T:view_all}}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
              </DockPanel>
            </RadioButton>
            <RadioButton x:Name="tabMine" Style="{StaticResource Nav}" GroupName="view">
              <DockPanel>
                <TextBlock DockPanel.Dock="Left" Style="{StaticResource Ico}" Text="&#xE72E;" Width="20" Margin="0,0,10,0"/>
                <Border DockPanel.Dock="Right" Style="{StaticResource Badge}" Background="{{C:MineBg}}"><TextBlock x:Name="cntMine" Text="0" FontSize="11.5" FlowDirection="LeftToRight" TextAlignment="Center" Foreground="{{C:MineFg}}"/></Border>
                <TextBlock Text="{{T:view_mine}}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
              </DockPanel>
            </RadioButton>
            <RadioButton x:Name="tabNew" Style="{StaticResource Nav}" GroupName="view">
              <DockPanel>
                <TextBlock DockPanel.Dock="Left" Style="{StaticResource Ico}" Text="&#xE734;" Width="20" Margin="0,0,10,0"/>
                <Border x:Name="badgeNew" DockPanel.Dock="Right" Style="{StaticResource Badge}"><TextBlock x:Name="cntNew" Text="0" FontSize="11.5" FlowDirection="LeftToRight" TextAlignment="Center" Foreground="{{C:Muted}}"/></Border>
                <TextBlock Text="{{T:view_new}}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
              </DockPanel>
            </RadioButton>

            <TextBlock Style="{StaticResource NavHead}" Text="{{T:nav_tools}}"/>
            <Button x:Name="btnRestorePoint" Style="{StaticResource NavBtn}">
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE777;" Width="20" Margin="0,0,10,0"/><TextBlock Text="{{T:restore_point}}"/></StackPanel>
            </Button>
            <Button x:Name="btnRestore" Style="{StaticResource NavBtn}">
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE7A7;" Width="20" Margin="0,0,10,0"/><TextBlock Text="{{T:undo_all}}"/></StackPanel>
            </Button>
            <Button x:Name="btnReport" Style="{StaticResource NavBtn}">
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE8A5;" Width="20" Margin="0,0,10,0"/><TextBlock Text="{{T:report}}"/></StackPanel>
            </Button>
            <Button x:Name="btnCsv" Style="{StaticResource NavBtn}">
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE9F9;" Width="20" Margin="0,0,10,0"/><TextBlock Text="{{T:csv}}"/></StackPanel>
            </Button>

            <TextBlock Style="{StaticResource NavHead}" Text="{{T:nav_boot}}"/>
            <Border Background="{{C:Surface}}" BorderBrush="{{C:Border}}" BorderThickness="1" CornerRadius="11" Padding="13,11" Margin="2,0" ToolTip="{{T:boot_tip}}">
              <StackPanel>
                <StackPanel Orientation="Horizontal">
                  <TextBlock Style="{StaticResource Ico}" Text="&#xEC4A;" Foreground="{{C:AccentText}}" Margin="0,0,8,0"/>
                  <TextBlock Text="{{T:boot_last}}" FontSize="12" Foreground="{{C:Muted}}"/>
                </StackPanel>
                <TextBlock x:Name="bootValue" Text="—" FontSize="24" FontWeight="Bold" Margin="0,4,0,0"/>
                <TextBlock x:Name="bootSub" FontSize="11.5" Foreground="{{C:Muted}}" TextWrapping="Wrap"/>
                <TextBlock x:Name="bootTrend" FontSize="11.5" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,2,0,0" Visibility="Collapsed"/>
                <TextBlock x:Name="bootUp" FontSize="11.5" Foreground="{{C:Subtle}}" Margin="0,6,0,0"/>
                <Button x:Name="btnMonCard" Style="{StaticResource BtnPrimary}" Margin="0,9,0,0" Padding="10,6" Visibility="Collapsed"><TextBlock Text="{{T:mon_enable}}" FontSize="12"/></Button>
                <Button x:Name="btnBoot" Style="{StaticResource Btn}" Margin="0,9,0,0" Padding="10,6">
                  <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE9D2;" FontSize="12" Margin="0,0,7,0"/><TextBlock Text="{{T:boot_open}}" FontSize="12"/></StackPanel>
                </Button>
              </StackPanel>
            </Border>
          </StackPanel>
        </ScrollViewer>
      </DockPanel>
    </Border>

    <!-- ===================== Main ===================== -->
    <Grid Grid.Column="1">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <DockPanel Grid.Row="0" Margin="26,18,26,0">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Border Style="{StaticResource SegHost}" ToolTip="{{T:zoom_tip}}" Padding="2">
            <StackPanel Orientation="Horizontal">
              <Button x:Name="btnZoomOut" AutomationProperties.Name="{{T:font_size}} -" Style="{StaticResource BtnGhost}" Margin="0" Padding="10,4"><TextBlock Text="A−" FlowDirection="LeftToRight" FontSize="12"/></Button>
              <TextBlock x:Name="zoomText" VerticalAlignment="Center" FlowDirection="LeftToRight" MinWidth="44" TextAlignment="Center" Text="100%" Foreground="{{C:Muted}}" FontWeight="SemiBold"/>
              <Button x:Name="btnZoomIn" AutomationProperties.Name="{{T:font_size}} +" Style="{StaticResource BtnGhost}" Margin="0" Padding="10,4"><TextBlock Text="A+" FlowDirection="LeftToRight" FontSize="14"/></Button>
            </StackPanel>
          </Border>
          <Button x:Name="btnRescan" Style="{StaticResource BtnPrimary}" Margin="8,3,0,3" Padding="16,8" ToolTip="F5">
            <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE72C;" Margin="0,0,8,0"/><TextBlock Text="{{T:rescan}}"/></StackPanel>
          </Button>
        </StackPanel>
        <StackPanel VerticalAlignment="Center" Margin="0,0,16,0">
          <TextBlock x:Name="pageTitle" FontSize="24" FontWeight="Bold" Text="{{T:view_all}}"/>
          <TextBlock x:Name="pageSub" Foreground="{{C:Muted}}" Margin="0,3,0,0" TextTrimming="CharacterEllipsis" Text="{{T:page_all_sub}}" ToolTip="{Binding Text, RelativeSource={RelativeSource Self}}"/>
        </StackPanel>
      </DockPanel>

      <StackPanel Grid.Row="1" Margin="26,8,26,0">
        <Border x:Name="adminBanner" Visibility="Collapsed" Background="{{C:WarnBg}}" BorderBrush="{{C:WarnBorder}}" BorderThickness="1" CornerRadius="10" Padding="12,8" Margin="0,4,0,0">
          <DockPanel>
            <Button x:Name="btnElevate" DockPanel.Dock="Right" Style="{StaticResource Btn}" Margin="10,0,0,0">
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xEA18;" Margin="0,0,7,0"/><TextBlock Text="{{T:run_admin}}"/></StackPanel>
            </Button>
            <TextBlock DockPanel.Dock="Left" Style="{StaticResource Ico}" Text="&#xE7BA;" Foreground="{{C:WarnFg}}" Margin="0,0,10,0"/>
            <TextBlock x:Name="bannerText" VerticalAlignment="Center" Foreground="{{C:WarnFg}}" TextWrapping="Wrap" Text="{{T:banner}}"/>
          </DockPanel>
        </Border>
        <Border x:Name="infoBanner" Visibility="Collapsed" Background="{{C:NewBg}}" BorderBrush="{{C:New}}" BorderThickness="1" CornerRadius="10" Padding="12,8" Margin="0,4,0,0">
          <DockPanel>
            <TextBlock DockPanel.Dock="Left" Style="{StaticResource Ico}" Text="&#xE946;" Foreground="{{C:NewFg}}" Margin="0,0,10,0"/>
            <TextBlock x:Name="infoText" VerticalAlignment="Center" Foreground="{{C:NewFg}}" TextWrapping="Wrap"/>
          </DockPanel>
        </Border>
        <Border x:Name="monStrip" Visibility="Collapsed" Background="{{C:AccentSoft2}}" BorderBrush="{{C:Accent}}" BorderThickness="1" CornerRadius="10" Padding="12,6" Margin="0,4,0,0">
          <DockPanel>
            <Button x:Name="btnMonNo" DockPanel.Dock="Right" AutomationProperties.Name="{{T:close}}" Style="{StaticResource BtnGhost}" Padding="8,6" Margin="2,0,-4,0" ToolTip="{{T:mon_later}}"><TextBlock Style="{StaticResource Ico}" Text="&#xE711;" FontSize="11" Foreground="{{C:Muted}}"/></Button>
            <Button x:Name="btnMonOn" DockPanel.Dock="Right" Style="{StaticResource BtnPrimary}" Margin="10,0,0,0"><TextBlock Text="{{T:mon_enable}}"/></Button>
            <TextBlock DockPanel.Dock="Left" Style="{StaticResource Ico}" Text="&#xEA8F;" Foreground="{{C:AccentText}}" Margin="0,0,10,0"/>
            <TextBlock VerticalAlignment="Center" TextWrapping="Wrap" Text="{{T:mon_pitch}}"/>
          </DockPanel>
        </Border>
      </StackPanel>

      <UniformGrid Grid.Row="2" Columns="5" Margin="20,6,20,0">
        <Button x:Name="cardSusp" Style="{StaticResource Card}" ToolTip="{{T:card_susp}}">
          <DockPanel>
            <Border DockPanel.Dock="Left" Width="36" Height="36" CornerRadius="10" Background="{{C:SuspBg}}" VerticalAlignment="Center"><TextBlock Style="{StaticResource Ico}" Text="&#xE7BA;" FontSize="17" Foreground="{{C:SuspFg}}"/></Border>
            <StackPanel Margin="11,0,0,0" VerticalAlignment="Center">
              <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock x:Name="cntSusp" Text="0" FontSize="22" FontWeight="Bold" FlowDirection="LeftToRight" TextAlignment="Left" Margin="0,0,8,0"/>
                <TextBlock x:Name="subSusp" Grid.Column="1" FontSize="11.5" Foreground="{{C:Muted}}" VerticalAlignment="Center" HorizontalAlignment="Right" TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>
              </Grid>
              <TextBlock Text="{{T:card_susp}}" FontWeight="SemiBold" FontSize="12.5" TextTrimming="CharacterEllipsis" Foreground="{{C:SuspFg}}"/>
            </StackPanel>
          </DockPanel>
        </Button>
        <Button x:Name="cardDisable" Style="{StaticResource Card}" ToolTip="{{T:card_disable}}">
          <DockPanel>
            <Border DockPanel.Dock="Left" Width="36" Height="36" CornerRadius="10" Background="{{C:DisBg}}" VerticalAlignment="Center"><TextBlock Style="{StaticResource Ico}" Text="&#xE7E8;" FontSize="17" Foreground="{{C:DisFg}}"/></Border>
            <StackPanel Margin="11,0,0,0" VerticalAlignment="Center">
              <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock x:Name="cntDisable" Text="0" FontSize="22" FontWeight="Bold" FlowDirection="LeftToRight" TextAlignment="Left" Margin="0,0,8,0"/>
                <TextBlock x:Name="subDisable" Grid.Column="1" FontSize="11.5" Foreground="{{C:Muted}}" VerticalAlignment="Center" HorizontalAlignment="Right" TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>
              </Grid>
              <TextBlock Text="{{T:card_disable}}" FontWeight="SemiBold" FontSize="12.5" TextTrimming="CharacterEllipsis" Foreground="{{C:DisFg}}"/>
            </StackPanel>
          </DockPanel>
        </Button>
        <Button x:Name="cardOptional" Style="{StaticResource Card}" ToolTip="{{T:card_optional}}">
          <DockPanel>
            <Border DockPanel.Dock="Left" Width="36" Height="36" CornerRadius="10" Background="{{C:OptBg}}" VerticalAlignment="Center"><TextBlock Style="{StaticResource Ico}" Text="&#xE9E9;" FontSize="17" Foreground="{{C:OptFg}}"/></Border>
            <StackPanel Margin="11,0,0,0" VerticalAlignment="Center">
              <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock x:Name="cntOptional" Text="0" FontSize="22" FontWeight="Bold" FlowDirection="LeftToRight" TextAlignment="Left" Margin="0,0,8,0"/>
                <TextBlock x:Name="subOptional" Grid.Column="1" FontSize="11.5" Foreground="{{C:Muted}}" VerticalAlignment="Center" HorizontalAlignment="Right" TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>
              </Grid>
              <TextBlock Text="{{T:card_optional}}" FontWeight="SemiBold" FontSize="12.5" TextTrimming="CharacterEllipsis" Foreground="{{C:OptFg}}"/>
            </StackPanel>
          </DockPanel>
        </Button>
        <Button x:Name="cardCritical" Style="{StaticResource Card}" ToolTip="{{T:card_critical}}">
          <DockPanel>
            <Border DockPanel.Dock="Left" Width="36" Height="36" CornerRadius="10" Background="{{C:CritBg}}" VerticalAlignment="Center"><TextBlock Style="{StaticResource Ico}" Text="&#xEA18;" FontSize="17" Foreground="{{C:CritFg}}"/></Border>
            <StackPanel Margin="11,0,0,0" VerticalAlignment="Center">
              <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock x:Name="cntCritical" Text="0" FontSize="22" FontWeight="Bold" FlowDirection="LeftToRight" TextAlignment="Left" Margin="0,0,8,0"/>
                <TextBlock x:Name="subCritical" Grid.Column="1" FontSize="11.5" Foreground="{{C:Muted}}" VerticalAlignment="Center" HorizontalAlignment="Right" TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>
              </Grid>
              <TextBlock Text="{{T:card_critical}}" FontWeight="SemiBold" FontSize="12.5" TextTrimming="CharacterEllipsis" Foreground="{{C:CritFg}}"/>
            </StackPanel>
          </DockPanel>
        </Button>
        <Button x:Name="cardNeutral" Style="{StaticResource Card}" ToolTip="{{T:card_neutral}}">
          <DockPanel>
            <Border DockPanel.Dock="Left" Width="36" Height="36" CornerRadius="10" Background="{{C:NeuBg}}" VerticalAlignment="Center"><TextBlock Style="{StaticResource Ico}" Text="&#xE930;" FontSize="17" Foreground="{{C:NeuFg}}"/></Border>
            <StackPanel Margin="11,0,0,0" VerticalAlignment="Center">
              <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock x:Name="cntNeutral" Text="0" FontSize="22" FontWeight="Bold" FlowDirection="LeftToRight" TextAlignment="Left" Margin="0,0,8,0"/>
                <TextBlock x:Name="subNeutral" Grid.Column="1" FontSize="11.5" Foreground="{{C:Muted}}" VerticalAlignment="Center" HorizontalAlignment="Right" TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>
              </Grid>
              <TextBlock Text="{{T:card_neutral}}" FontWeight="SemiBold" FontSize="12.5" TextTrimming="CharacterEllipsis" Foreground="{{C:NeuFg}}"/>
            </StackPanel>
          </DockPanel>
        </Button>
      </UniformGrid>

      <Border Grid.Row="3" Background="{{C:Surface}}" BorderBrush="{{C:Border}}" BorderThickness="1" CornerRadius="12" Margin="26,8,26,0" Padding="10,6">
        <StackPanel>
          <WrapPanel>
            <TextBox x:Name="txtSearch" Style="{StaticResource SearchBox}" Width="270" Tag="{{T:search_ph}}" Margin="3" ToolTip="{{T:search_tip}}"/>
            <Button x:Name="btnGoogle" Style="{StaticResource Btn}" ToolTip="{{T:google_tip}}">
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE774;" Margin="0,0,7,0"/><TextBlock Text="{{T:google}}"/></StackPanel>
            </Button>
            <Border x:Name="sepGoogle" Width="1" Background="{{C:Divider}}" Margin="8,6"/>
            <Border Style="{StaticResource SegHost}">
              <StackPanel Orientation="Horizontal">
                <RadioButton x:Name="rbAll" Style="{StaticResource Seg}" GroupName="kind" IsChecked="True" Content="{{T:kind_all}}"/>
                <RadioButton x:Name="rbSvc" Style="{StaticResource Seg}" GroupName="kind" Content="{{T:kind_svc}}"/>
                <RadioButton x:Name="rbStartup" Style="{StaticResource Seg}" GroupName="kind" Content="{{T:kind_startup}}"/>
                <RadioButton x:Name="rbTask" Style="{StaticResource Seg}" GroupName="kind" Content="{{T:kind_task}}"/>
              </StackPanel>
            </Border>
            <Button x:Name="btnFilters" Style="{StaticResource Btn}" ToolTip="{{T:filters_tip}}">
              <StackPanel Orientation="Horizontal">
                <TextBlock Style="{StaticResource Ico}" Text="&#xE71C;" Margin="0,0,7,0"/><TextBlock Text="{{T:filters}}"/>
                <Border x:Name="filtersDot" Width="7" Height="7" CornerRadius="4" Background="{{C:Accent}}" Margin="7,0,0,0" VerticalAlignment="Center" Visibility="Collapsed"/>
                <TextBlock Style="{StaticResource Ico}" Text="&#xE70D;" FontSize="9" Margin="8,1,0,0" Foreground="{{C:Muted}}"/>
              </StackPanel>
            </Button>
            <Popup x:Name="popFilters" PlacementTarget="{Binding ElementName=btnFilters}" Placement="Bottom" StaysOpen="False" AllowsTransparency="True" PopupAnimation="Fade" VerticalOffset="2">
              <Border Background="{{C:Surface}}" BorderBrush="{{C:Border2}}" BorderThickness="1" CornerRadius="12" Padding="14,10" Margin="10,4,10,14" MaxWidth="360">
                <Border.Effect><DropShadowEffect BlurRadius="16" ShadowDepth="3" Direction="270" Opacity="{{C:ShadowOp}}" Color="{{C:Shadow}}"/></Border.Effect>
                <StackPanel>
                  <CheckBox x:Name="chkActiveOnly" Style="{StaticResource Switch}" Content="{{T:active_only}}" Margin="0,5" HorizontalAlignment="Left"/>
                  <CheckBox x:Name="chkShowWin" Style="{StaticResource Switch}" Content="{{T:show_win}}" Margin="0,5" HorizontalAlignment="Left"/>
                  <Border Height="1" Background="{{C:Divider}}" Margin="0,8"/>
                  <CheckBox x:Name="chkExpert" Style="{StaticResource Switch}" BorderBrush="{{C:Danger}}" Content="{{T:expert}}" Margin="0,3" HorizontalAlignment="Left"/>
                  <TextBlock Text="{{T:expert_tip}}" FontSize="11.5" Foreground="{{C:Muted}}" TextWrapping="Wrap" Margin="46,2,0,2"/>
                </StackPanel>
              </Border>
            </Popup>
          </WrapPanel>
          <Border Height="1" Background="{{C:Divider}}" Margin="2,6,2,4"/>
          <DockPanel>
            <TextBlock x:Name="lblCount" DockPanel.Dock="Right" VerticalAlignment="Center" Margin="12,0,6,0" Foreground="{{C:Muted}}" TextTrimming="CharacterEllipsis" MaxWidth="460"/>
            <WrapPanel>
              <Button x:Name="btnSelectRec" Style="{StaticResource Btn}">
                <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE762;" Margin="0,0,7,0"/><TextBlock x:Name="selRecText" Text="{{T:sel_rec}}"/></StackPanel>
              </Button>
              <Button x:Name="btnClearSel" Style="{StaticResource Btn}">
                <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE711;" Margin="0,0,7,0"/><TextBlock Text="{{T:clear_sel}}"/></StackPanel>
              </Button>
              <Button x:Name="btnApply" Style="{StaticResource BtnDanger}">
                <StackPanel Orientation="Horizontal"><TextBlock x:Name="applyIcon" Style="{StaticResource Ico}" Text="&#xECE4;" Margin="0,0,7,0"/><TextBlock x:Name="applyText" Text="{{T:apply}}"/>
                  <Border x:Name="applyBadge" Background="#33FFFFFF" CornerRadius="8" Padding="7,0" Margin="8,0,0,0" MinWidth="22" Visibility="Collapsed"><TextBlock x:Name="applyCount" FontSize="12" Foreground="White" FlowDirection="LeftToRight" TextAlignment="Center"/></Border></StackPanel>
              </Button>
            </WrapPanel>
          </DockPanel>
        </StackPanel>
      </Border>

      <Grid Grid.Row="4" Margin="26,10,26,0">
        <Border Background="{{C:Surface}}" BorderBrush="{{C:Border}}" BorderThickness="1" CornerRadius="12">
          <DataGrid x:Name="grid" AutoGenerateColumns="False" CanUserAddRows="False" CanUserDeleteRows="False" CanUserResizeRows="False"
                    SelectionMode="Single" SelectionUnit="FullRow" HeadersVisibility="Column" GridLinesVisibility="Horizontal"
                    HorizontalGridLinesBrush="{{C:Divider}}" Background="Transparent" BorderThickness="0" Foreground="{{C:Text}}"
                    MinRowHeight="46" RowHeaderWidth="0" Margin="1,1,1,6"
                    EnableRowVirtualization="True" VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling" VirtualizingPanel.ScrollUnit="Pixel">
            <DataGrid.ColumnHeaderStyle>
              <Style TargetType="DataGridColumnHeader">
                <Setter Property="Foreground" Value="{{C:Muted}}"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="FontSize" Value="12"/><Setter Property="Cursor" Value="Hand"/>
                <Setter Property="Template">
                  <Setter.Value>
                    <ControlTemplate TargetType="DataGridColumnHeader">
                      <Grid Background="{{C:Surface}}">
                        <Border BorderBrush="{{C:Border}}" BorderThickness="0,0,0,1" Padding="10,11,6,10">
                          <DockPanel>
                            <TextBlock x:Name="arrow" DockPanel.Dock="Right" Style="{StaticResource Ico}" FontSize="9" Margin="6,0,0,0" Foreground="{{C:AccentText}}" Visibility="Collapsed" Text="&#xE70E;"/>
                            <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="Left" FlowDirection="{{TFLOW}}"/>
                          </DockPanel>
                        </Border>
                        <Thumb x:Name="PART_LeftHeaderGripper" HorizontalAlignment="Left" Style="{StaticResource Grip}"/>
                        <Thumb x:Name="PART_RightHeaderGripper" HorizontalAlignment="Right" Style="{StaticResource Grip}"/>
                      </Grid>
                      <ControlTemplate.Triggers>
                        <Trigger Property="SortDirection" Value="Ascending"><Setter TargetName="arrow" Property="Visibility" Value="Visible"/></Trigger>
                        <Trigger Property="SortDirection" Value="Descending"><Setter TargetName="arrow" Property="Visibility" Value="Visible"/><Setter TargetName="arrow" Property="Text" Value="&#xE70D;"/></Trigger>
                      </ControlTemplate.Triggers>
                    </ControlTemplate>
                  </Setter.Value>
                </Setter>
              </Style>
            </DataGrid.ColumnHeaderStyle>
            <DataGrid.RowStyle>
              <Style TargetType="DataGridRow">
                <Setter Property="Background" Value="Transparent"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
                <Style.Triggers>
                  <DataTrigger Binding="{Binding Selected}" Value="True"><Setter Property="Background" Value="{{C:AccentSoft2}}"/></DataTrigger>
                  <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{{C:Hover}}"/></Trigger>
                  <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="{{C:AccentSoft}}"/></Trigger>
                  <DataTrigger Binding="{Binding Active}" Value="False"><Setter Property="Opacity" Value="0.6"/></DataTrigger>
                </Style.Triggers>
              </Style>
            </DataGrid.RowStyle>
            <DataGrid.CellStyle>
              <Style TargetType="DataGridCell">
                <Setter Property="BorderThickness" Value="0"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/><Setter Property="Foreground" Value="{{C:Text}}"/>
                <Setter Property="Template">
                  <Setter.Value>
                    <ControlTemplate TargetType="DataGridCell">
                      <Border Background="Transparent" Padding="10,4"><ContentPresenter VerticalAlignment="Center"/></Border>
                    </ControlTemplate>
                  </Setter.Value>
                </Setter>
                <Style.Triggers>
                  <Trigger Property="IsSelected" Value="True"><Setter Property="Foreground" Value="{{C:Text}}"/><Setter Property="Background" Value="Transparent"/></Trigger>
                </Style.Triggers>
              </Style>
            </DataGrid.CellStyle>
            <DataGrid.Columns>
              <DataGridTemplateColumn Width="46" SortMemberPath="Selected">
                <DataGridTemplateColumn.CellTemplate>
                  <DataTemplate><CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center"/></DataTemplate>
                </DataGridTemplateColumn.CellTemplate>
              </DataGridTemplateColumn>
              <DataGridTemplateColumn Header="{{T:col_cat}}" Width="188" SortMemberPath="SortOrder" IsReadOnly="True">
                <DataGridTemplateColumn.CellTemplate>
                  <DataTemplate>
                    <StackPanel Orientation="Horizontal">
                      <Border x:Name="b" CornerRadius="11" Padding="8,3,10,3" Background="{{C:NeuBg}}">
                        <StackPanel Orientation="Horizontal">
                          <Ellipse x:Name="d" Width="7" Height="7" Fill="{{C:NeuDot}}" VerticalAlignment="Center" Margin="0,0,6,0"/>
                          <TextBlock x:Name="t" Text="{Binding CatText}" FontWeight="SemiBold" FontSize="12" Foreground="{{C:NeuFg}}" FlowDirection="{{TFLOW}}"/>
                        </StackPanel>
                      </Border>
                      <TextBlock x:Name="lock" Style="{StaticResource Ico}" Text="&#xE72E;" FontSize="12" Margin="7,0,0,0" Visibility="Collapsed" Foreground="{{C:Mine}}" ToolTip="{{T:mine_tip}}"/>
                    </StackPanel>
                    <DataTemplate.Triggers>
                      <DataTrigger Binding="{Binding CatKey}" Value="suspicious"><Setter TargetName="b" Property="Background" Value="{{C:SuspBg}}"/><Setter TargetName="t" Property="Foreground" Value="{{C:SuspFg}}"/><Setter TargetName="d" Property="Fill" Value="{{C:SuspDot}}"/></DataTrigger>
                      <DataTrigger Binding="{Binding CatKey}" Value="disable"><Setter TargetName="b" Property="Background" Value="{{C:DisBg}}"/><Setter TargetName="t" Property="Foreground" Value="{{C:DisFg}}"/><Setter TargetName="d" Property="Fill" Value="{{C:DisDot}}"/></DataTrigger>
                      <DataTrigger Binding="{Binding CatKey}" Value="optional"><Setter TargetName="b" Property="Background" Value="{{C:OptBg}}"/><Setter TargetName="t" Property="Foreground" Value="{{C:OptFg}}"/><Setter TargetName="d" Property="Fill" Value="{{C:OptDot}}"/></DataTrigger>
                      <DataTrigger Binding="{Binding CatKey}" Value="critical"><Setter TargetName="b" Property="Background" Value="{{C:CritBg}}"/><Setter TargetName="t" Property="Foreground" Value="{{C:CritFg}}"/><Setter TargetName="d" Property="Fill" Value="{{C:CritDot}}"/></DataTrigger>
                      <DataTrigger Binding="{Binding IsMine}" Value="True"><Setter TargetName="lock" Property="Visibility" Value="Visible"/></DataTrigger>
                    </DataTemplate.Triggers>
                  </DataTemplate>
                </DataGridTemplateColumn.CellTemplate>
              </DataGridTemplateColumn>
              <DataGridTextColumn Header="{{T:col_date}}" Binding="{Binding DisabledOn}" Width="130" IsReadOnly="True" Visibility="Collapsed" ElementStyle="{StaticResource CellLtr}"/>
              <DataGridTemplateColumn Header="{{T:col_name}}" Width="290" SortMemberPath="DisplayName" IsReadOnly="True">
                <DataGridTemplateColumn.CellTemplate>
                  <DataTemplate>
                    <DockPanel>
                      <ContentControl DockPanel.Dock="Left" Content="{Binding}" ContentTemplate="{StaticResource ItemIcon}" Margin="0,0,10,0" VerticalAlignment="Center" Focusable="False" IsTabStop="False"/>
                      <StackPanel VerticalAlignment="Center">
                        <DockPanel>
                          <Border x:Name="nb" DockPanel.Dock="Left" Background="{{C:NewBg}}" CornerRadius="5" Padding="5,0,5,1" Margin="0,0,6,0" VerticalAlignment="Center" Visibility="Collapsed" ToolTip="{Binding NewNote}">
                            <TextBlock x:Name="nt" Text="{{T:new_badge}}" FontSize="10.5" FontWeight="Bold" Foreground="{{C:NewFg}}" FlowDirection="{{TFLOW}}"/>
                          </Border>
                          <TextBlock Text="{Binding DisplayName}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" FlowDirection="LeftToRight" TextAlignment="Left"/>
                        </DockPanel>
                        <TextBlock FontSize="11.5" Foreground="{{C:Subtle}}" TextTrimming="CharacterEllipsis" FlowDirection="{{TFLOW}}" TextAlignment="{{TALIGN}}"><Run Text="{Binding KindText, Mode=OneWay}"/><Run Text="  ·  "/><Run Text="{Binding Publisher, Mode=OneWay}"/><Run Text="&#x200E;"/></TextBlock>
                      </StackPanel>
                    </DockPanel>
                    <DataTemplate.Triggers>
                      <DataTrigger Binding="{Binding IsNew}" Value="True"><Setter TargetName="nb" Property="Visibility" Value="Visible"/></DataTrigger>
                      <DataTrigger Binding="{Binding IsChanged}" Value="True"><Setter TargetName="nt" Property="Text" Value="{{T:changed_badge}}"/></DataTrigger>
                    </DataTemplate.Triggers>
                  </DataTemplate>
                </DataGridTemplateColumn.CellTemplate>
              </DataGridTemplateColumn>
              <DataGridTemplateColumn Header="{{T:col_status}}" Width="140" SortMemberPath="RawStatus" IsReadOnly="True">
                <DataGridTemplateColumn.CellTemplate>
                  <DataTemplate>
                    <StackPanel VerticalAlignment="Center">
                      <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="sd" Width="8" Height="8" Fill="{{C:Subtle}}" Margin="0,0,8,0" VerticalAlignment="Center"/>
                        <TextBlock Text="{Binding Status}" FlowDirection="{{TFLOW}}" TextTrimming="CharacterEllipsis"/>
                      </StackPanel>
                      <TextBlock Text="{Binding StartMode}" FontSize="11.5" Foreground="{{C:Subtle}}" Margin="16,0,0,0" FlowDirection="{{TFLOW}}" TextAlignment="{{TALIGN}}" TextTrimming="CharacterEllipsis" ToolTip="{{T:col_start}}"/>
                    </StackPanel>
                    <DataTemplate.Triggers>
                      <DataTrigger Binding="{Binding RawStatus}" Value="Running"><Setter TargetName="sd" Property="Fill" Value="{{C:CritDot}}"/></DataTrigger>
                    </DataTemplate.Triggers>
                  </DataTemplate>
                </DataGridTemplateColumn.CellTemplate>
              </DataGridTemplateColumn>
              <DataGridTemplateColumn Header="{{T:col_impact}}" Width="104" SortMemberPath="ImpactSort" IsReadOnly="True">
                <DataGridTemplateColumn.CellTemplate>
                  <DataTemplate>
                    <StackPanel VerticalAlignment="Center" Background="Transparent" ToolTip="{Binding ImpactTip}">
                      <StackPanel x:Name="ip" Orientation="Horizontal" Visibility="Collapsed">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,7,0">
                          <Border x:Name="b1" Width="3" Height="5" CornerRadius="1" VerticalAlignment="Bottom" Background="{{C:CritDot}}"/>
                          <Border x:Name="b2" Width="3" Height="8" CornerRadius="1" VerticalAlignment="Bottom" Margin="2,0,0,0" Background="{{C:Border2}}"/>
                          <Border x:Name="b3" Width="3" Height="11" CornerRadius="1" VerticalAlignment="Bottom" Margin="2,0,0,0" Background="{{C:Border2}}"/>
                        </StackPanel>
                        <TextBlock Text="{Binding DelayText}" FlowDirection="{{TFLOW}}"/>
                      </StackPanel>
                      <TextBlock Text="{Binding MemoryText}" FontSize="11.5" Foreground="{{C:Subtle}}" FlowDirection="LeftToRight" TextAlignment="Left"/>
                    </StackPanel>
                    <DataTemplate.Triggers>
                      <DataTrigger Binding="{Binding ImpactKey}" Value="low"><Setter TargetName="ip" Property="Visibility" Value="Visible"/></DataTrigger>
                      <DataTrigger Binding="{Binding ImpactKey}" Value="medium"><Setter TargetName="ip" Property="Visibility" Value="Visible"/><Setter TargetName="b1" Property="Background" Value="{{C:OptDot}}"/><Setter TargetName="b2" Property="Background" Value="{{C:OptDot}}"/></DataTrigger>
                      <DataTrigger Binding="{Binding ImpactKey}" Value="high"><Setter TargetName="ip" Property="Visibility" Value="Visible"/><Setter TargetName="b1" Property="Background" Value="{{C:SuspDot}}"/><Setter TargetName="b2" Property="Background" Value="{{C:SuspDot}}"/><Setter TargetName="b3" Property="Background" Value="{{C:SuspDot}}"/></DataTrigger>
                    </DataTemplate.Triggers>
                  </DataTemplate>
                </DataGridTemplateColumn.CellTemplate>
              </DataGridTemplateColumn>
              <DataGridTextColumn Header="{{T:col_why}}" Binding="{Binding Reason}" Width="*" MinWidth="150" IsReadOnly="True">
                <DataGridTextColumn.ElementStyle>
                  <Style TargetType="TextBlock" BasedOn="{StaticResource CellText}"><Setter Property="Foreground" Value="{{C:Muted}}"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="MaxHeight" Value="36"/><Setter Property="ToolTip" Value="{Binding Reason}"/></Style>
                </DataGridTextColumn.ElementStyle>
              </DataGridTextColumn>
            </DataGrid.Columns>
          </DataGrid>
        </Border>
        <Border x:Name="emptyState" Visibility="Collapsed" Background="{{C:Surface}}" BorderBrush="{{C:Border}}" BorderThickness="1" CornerRadius="12" Margin="0,46,0,0">
          <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="520" Margin="20">
            <Border Width="64" Height="64" CornerRadius="32" Background="{{C:AccentSoft}}" HorizontalAlignment="Center">
              <TextBlock x:Name="emptyIcon" Style="{StaticResource Ico}" FontSize="26" Foreground="{{C:AccentText}}" Text="&#xE72E;"/>
            </Border>
            <TextBlock x:Name="emptyTitle" FontSize="17" FontWeight="SemiBold" TextAlignment="Center" Margin="0,14,0,0" TextWrapping="Wrap"/>
            <TextBlock x:Name="emptyText" TextWrapping="Wrap" TextAlignment="Center" Foreground="{{C:Muted}}" Margin="0,6,0,0"/>
          </StackPanel>
        </Border>
      </Grid>

      <Grid Grid.Row="5" Margin="26,10,26,0">
        <Border x:Name="detailsHint" Background="{{C:Surface}}" CornerRadius="12" Padding="16,10" BorderBrush="{{C:Border}}" BorderThickness="1">
          <StackPanel Orientation="Horizontal">
            <TextBlock Style="{StaticResource Ico}" Text="&#xE946;" Foreground="{{C:Subtle}}" Margin="0,0,10,0"/>
            <TextBlock Foreground="{{C:Muted}}" Text="{{T:details_hint}}"/>
          </StackPanel>
        </Border>
        <Border x:Name="details" Background="{{C:Surface}}" CornerRadius="12" Padding="16,12" BorderBrush="{{C:Border}}" BorderThickness="1"
                Visibility="Collapsed" DataContext="{Binding SelectedItem, ElementName=grid}">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <StackPanel Margin="0,0,16,0">
              <WrapPanel>
                <ContentControl Content="{Binding}" ContentTemplate="{StaticResource ItemIcon}" Margin="0,0,10,0" VerticalAlignment="Center" Focusable="False" IsTabStop="False"/>
                <TextBlock x:Name="dName" Text="{Binding DisplayName}" ToolTip="{Binding DisplayName}" TextTrimming="CharacterEllipsis" FontSize="16" FontWeight="Bold" FlowDirection="LeftToRight" TextAlignment="Left" VerticalAlignment="Center" Margin="0,0,10,0"/>
                <TextBlock x:Name="dPub" Text="{Binding Publisher}" Foreground="{{C:Muted}}" FlowDirection="LeftToRight" TextAlignment="Left" VerticalAlignment="Center" Margin="0,1,12,0"/>
                <Border x:Name="dCatPill" CornerRadius="11" Padding="9,2" VerticalAlignment="Center" Margin="0,0,8,0">
                  <StackPanel Orientation="Horizontal">
                    <Ellipse x:Name="dCatDot" Width="7" Height="7" VerticalAlignment="Center" Margin="0,0,6,0"/>
                    <TextBlock x:Name="dCatText" FontWeight="SemiBold" FontSize="12"/>
                  </StackPanel>
                </Border>
                <Border x:Name="mineBadge" Background="{{C:MineBg}}" CornerRadius="11" Padding="9,2" VerticalAlignment="Center" Visibility="Collapsed" Margin="0,0,8,0">
                  <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE72E;" FontSize="11" Foreground="{{C:MineFg}}" Margin="0,0,6,0"/><TextBlock x:Name="mineText" Foreground="{{C:MineFg}}" FontWeight="SemiBold" FontSize="12"/></StackPanel>
                </Border>
                <Border x:Name="newBadge" Background="{{C:NewBg}}" CornerRadius="11" Padding="9,2" VerticalAlignment="Center" Visibility="Collapsed">
                  <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE734;" FontSize="11" Foreground="{{C:NewFg}}" Margin="0,0,6,0"/><TextBlock x:Name="newText" Foreground="{{C:NewFg}}" FontWeight="SemiBold" FontSize="12"/></StackPanel>
                </Border>
              </WrapPanel>
              <TextBlock x:Name="dReason" Text="{Binding Reason}" ToolTip="{Binding Reason}" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" Margin="0,6,0,0"/>
              <TextBlock x:Name="dImpact" Foreground="{{C:Muted}}" Margin="0,3,0,0" TextWrapping="Wrap" Visibility="Collapsed"/>
              <TextBlock x:Name="descText" Text="{Binding Description}" TextWrapping="NoWrap" TextTrimming="CharacterEllipsis" Foreground="{{C:Muted}}" Margin="0,2,0,0" ToolTip="{Binding Description}"/>
              <Grid x:Name="dInfo" Margin="0,7,0,0">
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="3*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="2*"/></Grid.ColumnDefinitions>
                <Grid.RowDefinitions><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
                <TextBlock Grid.Row="0" Style="{StaticResource Lbl}" Text="{{T:lbl_cmd}}"/>
                <TextBox   Grid.Row="0" Grid.Column="1" Grid.ColumnSpan="3" Style="{StaticResource Val}" Text="{Binding CommandLine, Mode=OneWay}"/>
                <TextBlock Grid.Row="1" Style="{StaticResource Lbl}" Text="{{T:lbl_loc}}"/>
                <TextBox   Grid.Row="1" Grid.Column="1" Style="{StaticResource ValText}" Text="{Binding Location, Mode=OneWay}"/>
                <TextBlock Grid.Row="1" Grid.Column="2" Style="{StaticResource Lbl}" Text="{{T:lbl_sig}}" Margin="14,2,12,2"/>
                <TextBox   Grid.Row="1" Grid.Column="3" Style="{StaticResource ValText}" Text="{Binding Signature, Mode=OneWay}"/>
              </Grid>
            </StackPanel>
            <WrapPanel Grid.Column="1" VerticalAlignment="Top" MaxWidth="430">
              <Button x:Name="btnRevert" Style="{StaticResource BtnMine}"><StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE7A7;" Margin="0,0,7,0"/><TextBlock Text="{{T:b_revert}}"/></StackPanel></Button>
              <Button x:Name="btnDisable" Style="{StaticResource BtnDanger}"><StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xECE4;" Margin="0,0,7,0"/><TextBlock Text="{{T:b_disable}}"/></StackPanel></Button>
              <Button x:Name="btnEnable" Style="{StaticResource BtnGood}"><StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE73E;" Margin="0,0,7,0"/><TextBlock Text="{{T:b_enable}}"/></StackPanel></Button>
              <Button x:Name="btnManual" Style="{StaticResource Btn}" ToolTip="{{T:b_manual_tip}}"><StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE77B;" Margin="0,0,7,0"/><TextBlock Text="{{T:b_manual}}"/></StackPanel></Button>
              <Button x:Name="btnAuto" Style="{StaticResource Btn}"><StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE945;" Margin="0,0,7,0"/><TextBlock Text="{{T:b_auto}}"/></StackPanel></Button>
              <Button x:Name="btnStop" Style="{StaticResource Btn}"><StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE71A;" Margin="0,0,7,0"/><TextBlock Text="{{T:b_stop}}"/></StackPanel></Button>
              <Button x:Name="btnStart" Style="{StaticResource Btn}"><StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE768;" Margin="0,0,7,0"/><TextBlock Text="{{T:b_start}}"/></StackPanel></Button>
              <Border Width="1" Height="22" Background="{{C:Divider}}" Margin="6,0" VerticalAlignment="Center"/>
              <Button x:Name="btnOpen" AutomationProperties.Name="{{T:b_open}}" Style="{StaticResource BtnGhost}" Padding="9,7" ToolTip="{{T:b_open}}"><TextBlock Style="{StaticResource Ico}" Text="&#xE838;" FontSize="15"/></Button>
              <Button x:Name="btnWeb" AutomationProperties.Name="{{T:b_web}}" Style="{StaticResource BtnGhost}" Padding="9,7" ToolTip="{{T:b_web_tip}}"><TextBlock Style="{StaticResource Ico}" Text="&#xE774;" FontSize="15"/></Button>
              <Button x:Name="btnVT" AutomationProperties.Name="{{T:b_vt}}" Style="{StaticResource BtnGhost}" Padding="9,7" ToolTip="{{T:b_vt_tip}}"><TextBlock Style="{StaticResource Ico}" Text="&#xEBE8;" FontSize="15"/></Button>
              <Button x:Name="btnWin" AutomationProperties.Name="{{T:b_win}}" Style="{StaticResource BtnGhost}" Padding="9,7" ToolTip="{{T:b_win_tip}}"><TextBlock Style="{StaticResource Ico}" Text="&#xE8E5;" FontSize="15"/></Button>
            </WrapPanel>
            <Button x:Name="btnCloseDetails" Grid.Column="2" AutomationProperties.Name="{{T:close}}" Style="{StaticResource BtnGhost}" Padding="8,7" Margin="6,3,-6,3" VerticalAlignment="Top" ToolTip="{{T:details_close}}"><TextBlock Style="{StaticResource Ico}" Text="&#xE711;" FontSize="12" Foreground="{{C:Muted}}"/></Button>
          </Grid>
        </Border>
      </Grid>

      <DockPanel Grid.Row="6" Margin="28,8,28,10">
        <TextBlock x:Name="verText" DockPanel.Dock="Right" Foreground="{{C:Subtle}}" FontSize="12" FlowDirection="LeftToRight"/>
        <TextBlock x:Name="statusText" Foreground="{{C:Muted}}" FontSize="12" Text="{{T:ready}}" TextTrimming="CharacterEllipsis" Margin="0,0,16,0"/>
      </DockPanel>

      <Grid x:Name="scanOverlay" Grid.RowSpan="7" Background="{{C:Overlay}}" Visibility="Collapsed">
        <Grid Width="430" HorizontalAlignment="Center" VerticalAlignment="Center">
          <Border CornerRadius="16" Background="{{C:Surface}}">
            <Border.Effect><DropShadowEffect BlurRadius="34" ShadowDepth="6" Direction="270" Opacity="{{C:ShadowOp}}" Color="{{C:Shadow}}"/></Border.Effect>
          </Border>
          <Border Background="{{C:Surface}}" BorderBrush="{{C:Border}}" BorderThickness="1" CornerRadius="16" Padding="26,22">
            <StackPanel>
              <StackPanel Orientation="Horizontal">
                <TextBlock Style="{StaticResource Ico}" Text="&#xE721;" FontSize="18" Foreground="{{C:AccentText}}" Margin="0,0,10,0"/>
                <TextBlock Text="{{T:scan_title}}" FontSize="18" FontWeight="Bold"/>
              </StackPanel>
              <TextBlock x:Name="scanText" Foreground="{{C:Muted}}" Margin="0,10,0,14" TextTrimming="CharacterEllipsis"/>
              <ProgressBar x:Name="scanProgress" Minimum="0" Maximum="100" Value="0"/>
            </StackPanel>
          </Border>
        </Grid>
      </Grid>
    </Grid>
  </Grid>
</Window>
'@


# ======================================================================
#  نافذة الإعدادات / Settings window
# ======================================================================
$script:SettingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="{{T:set_title}}" Width="560" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"
        FlowDirection="{{FLOW}}" FontFamily="Segoe UI" FontSize="13" Background="{{C:Bg}}" Foreground="{{C:Text}}" ShowInTaskbar="False"
        UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <Window.Resources>
{{RES}}
    <Style x:Key="Sec" TargetType="TextBlock">
      <Setter Property="FlowDirection" Value="{{TFLOW}}"/><Setter Property="TextAlignment" Value="{{TALIGN}}"/>
      <Setter Property="FontSize" Value="14"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
  </Window.Resources>
  <StackPanel Margin="22,20,22,18">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,16">
      <Border Width="36" Height="36" CornerRadius="10" Background="{{C:AccentSoft}}"><TextBlock Style="{StaticResource Ico}" Text="&#xE713;" FontSize="17" Foreground="{{C:AccentText}}"/></Border>
      <TextBlock Text="{{T:set_title}}" FontSize="21" FontWeight="Bold" VerticalAlignment="Center" Margin="12,0,0,0"/>
    </StackPanel>

    <Border Style="{StaticResource Panel}">
      <StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,0,0,10"><TextBlock Style="{StaticResource Ico}" Text="&#xE774;" Foreground="{{C:Muted}}" Margin="0,0,9,0"/><TextBlock Style="{StaticResource Sec}" Text="{{T:set_lang}}"/></StackPanel>
        <Border Style="{StaticResource SegHost}" HorizontalAlignment="Left" Margin="0">
          <StackPanel Orientation="Horizontal">
            <RadioButton x:Name="sLangAr" Style="{StaticResource Seg}" GroupName="lang" Content="العربية" MinWidth="110"/>
            <RadioButton x:Name="sLangEn" Style="{StaticResource Seg}" GroupName="lang" Content="English" MinWidth="110"/>
          </StackPanel>
        </Border>
      </StackPanel>
    </Border>

    <Border Style="{StaticResource Panel}">
      <StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,0,0,10"><TextBlock Style="{StaticResource Ico}" Text="&#xE790;" Foreground="{{C:Muted}}" Margin="0,0,9,0"/><TextBlock Style="{StaticResource Sec}" Text="{{T:set_theme}}"/></StackPanel>
        <Border Style="{StaticResource SegHost}" HorizontalAlignment="Left" Margin="0">
          <StackPanel Orientation="Horizontal">
            <RadioButton x:Name="sThLight" Style="{StaticResource Seg}" GroupName="theme" MinWidth="100">
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE706;" FontSize="12" Margin="0,0,7,0"/><TextBlock Text="{{T:theme_light}}"/></StackPanel>
            </RadioButton>
            <RadioButton x:Name="sThDark" Style="{StaticResource Seg}" GroupName="theme" MinWidth="100">
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE708;" FontSize="12" Margin="0,0,7,0"/><TextBlock Text="{{T:theme_dark}}"/></StackPanel>
            </RadioButton>
            <RadioButton x:Name="sThMid" Style="{StaticResource Seg}" GroupName="theme" MinWidth="90">
              <StackPanel Orientation="Horizontal"><Ellipse Width="10" Height="10" Fill="Black" Stroke="{{C:Subtle}}" StrokeThickness="1" Margin="0,0,7,0" VerticalAlignment="Center"/><TextBlock Text="{{T:theme_midnight}}"/></StackPanel>
            </RadioButton>
            <RadioButton x:Name="sThSys" Style="{StaticResource Seg}" GroupName="theme" MinWidth="120">
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE7F4;" FontSize="12" Margin="0,0,7,0"/><TextBlock Text="{{T:theme_system}}"/></StackPanel>
            </RadioButton>
          </StackPanel>
        </Border>
        <StackPanel Orientation="Horizontal" Margin="0,16,0,8"><TextBlock Style="{StaticResource Ico}" Text="&#xE2B1;" Foreground="{{C:Muted}}" Margin="0,0,9,0"/><TextBlock Style="{StaticResource Sec}" Text="{{T:set_accent}}"/></StackPanel>
        <WrapPanel>{{SWATCHES}}</WrapPanel>
      </StackPanel>
    </Border>

    <Border Style="{StaticResource Panel}">
      <StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,0,0,10"><TextBlock Style="{StaticResource Ico}" Text="&#xE8D2;" Foreground="{{C:Muted}}" Margin="0,0,9,0"/><TextBlock Style="{StaticResource Sec}" Text="{{T:font_size}}"/></StackPanel>
        <Border Style="{StaticResource SegHost}" HorizontalAlignment="Left" Margin="0">
          <StackPanel Orientation="Horizontal">
            <RadioButton x:Name="sZ90" Style="{StaticResource Seg}" GroupName="zoom" MinWidth="66" FontSize="12"><TextBlock Text="90%" FlowDirection="LeftToRight"/></RadioButton>
            <RadioButton x:Name="sZ100" Style="{StaticResource Seg}" GroupName="zoom" MinWidth="66" FontSize="13"><TextBlock Text="100%" FlowDirection="LeftToRight"/></RadioButton>
            <RadioButton x:Name="sZ115" Style="{StaticResource Seg}" GroupName="zoom" MinWidth="66" FontSize="14"><TextBlock Text="115%" FlowDirection="LeftToRight"/></RadioButton>
            <RadioButton x:Name="sZ130" Style="{StaticResource Seg}" GroupName="zoom" MinWidth="66" FontSize="15"><TextBlock Text="130%" FlowDirection="LeftToRight"/></RadioButton>
            <RadioButton x:Name="sZ150" Style="{StaticResource Seg}" GroupName="zoom" MinWidth="66" FontSize="16"><TextBlock Text="150%" FlowDirection="LeftToRight"/></RadioButton>
          </StackPanel>
        </Border>
      </StackPanel>
    </Border>

    <Border Style="{StaticResource Panel}">
      <StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,0,0,10"><TextBlock Style="{StaticResource Ico}" Text="&#xE90F;" Foreground="{{C:Muted}}" Margin="0,0,9,0"/><TextBlock Style="{StaticResource Sec}" Text="{{T:set_general}}"/></StackPanel>
        <CheckBox x:Name="sMon" Style="{StaticResource Switch}" Content="{{T:set_mon}}" Margin="0,3" HorizontalAlignment="Left"/>
        <TextBlock Text="{{T:set_mon_d}}" FontSize="11.5" Foreground="{{C:Muted}}" TextWrapping="Wrap" Margin="46,0,0,8"/>
        <CheckBox x:Name="sShowWin" Style="{StaticResource Switch}" Content="{{T:set_showwin}}" Margin="0,3" HorizontalAlignment="Left"/>
        <CheckBox x:Name="sConfirm" Style="{StaticResource Switch}" Content="{{T:set_confirm}}" Margin="0,7,0,10" HorizontalAlignment="Left"/>
        <WrapPanel>
          <Button x:Name="sData" Style="{StaticResource Btn}" Margin="0,3,6,3">
            <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE838;" Margin="0,0,7,0"/><TextBlock Text="{{T:set_data}}"/></StackPanel>
          </Button>
          <Button x:Name="sClearMine" Style="{StaticResource Btn}">
            <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE74D;" Margin="0,0,7,0"/><TextBlock Text="{{T:set_clear_mine}}"/></StackPanel>
          </Button>
        </WrapPanel>
      </StackPanel>
    </Border>

    <TextBlock Text="{{T:set_note}}" Foreground="{{C:Muted}}" FontSize="12" TextWrapping="Wrap" Margin="2,0,2,14"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
      <Button x:Name="sCancel" Style="{StaticResource Btn}" Content="{{T:cancel}}" MinWidth="96" IsCancel="True"/>
      <Button x:Name="sSave" Style="{StaticResource BtnPrimary}" MinWidth="110" IsDefault="True">
        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE73E;" Margin="0,0,7,0"/><TextBlock Text="{{T:save}}"/></StackPanel>
      </Button>
    </StackPanel>
  </StackPanel>
</Window>
'@

# ======================================================================
#  نافذة «حول» / About window
# ======================================================================
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="{{T:about}}" Width="500" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"
        FlowDirection="{{FLOW}}" FontFamily="Segoe UI" FontSize="13" Background="{{C:Bg}}" Foreground="{{C:Text}}" ShowInTaskbar="False"
        UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <Window.Resources>
{{RES}}
  </Window.Resources>
  <StackPanel Margin="26,26,26,20">
    <ContentControl HorizontalAlignment="Center">{{LOGO64}}</ContentControl>
    <TextBlock Text="BootLens" FontSize="26" FontWeight="Bold" HorizontalAlignment="Center" TextAlignment="Center" FlowDirection="LeftToRight" Margin="0,12,0,0"/>
    <TextBlock Text="مِنظار" FontSize="15" Foreground="{{C:AccentText}}" FontWeight="SemiBold" HorizontalAlignment="Center" TextAlignment="Center" FlowDirection="RightToLeft"/>
    <Border HorizontalAlignment="Center" Background="{{C:Surface2}}" CornerRadius="10" Padding="10,2" Margin="0,8,0,0">
      <TextBlock x:Name="aVer" FontSize="12" Foreground="{{C:Muted}}" TextAlignment="Center"/>
    </Border>
    <TextBlock Text="{{T:about_desc}}" TextWrapping="Wrap" TextAlignment="Center" HorizontalAlignment="Center" Foreground="{{C:Muted}}" Margin="0,14,0,16"/>
    <Border Style="{StaticResource Panel}">
      <StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,0,0,8">
          <TextBlock Style="{StaticResource Ico}" Text="&#xEA18;" Foreground="{{C:Good}}" Margin="0,0,9,0"/>
          <TextBlock Text="{{T:about_privacy}}" FontWeight="SemiBold" FontSize="14"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,3"><TextBlock Style="{StaticResource Ico}" Text="&#xE73E;" FontSize="12" Foreground="{{C:Good}}" Margin="2,0,10,0"/><TextBlock Text="{{T:about_p1}}" TextWrapping="Wrap" MaxWidth="360"/></StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,3"><TextBlock Style="{StaticResource Ico}" Text="&#xE73E;" FontSize="12" Foreground="{{C:Good}}" Margin="2,0,10,0"/><TextBlock Text="{{T:about_p2}}" TextWrapping="Wrap" MaxWidth="360"/></StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,3"><TextBlock Style="{StaticResource Ico}" Text="&#xE73E;" FontSize="12" Foreground="{{C:Good}}" Margin="2,0,10,0"/><TextBlock Text="{{T:about_p3}}" TextWrapping="Wrap" MaxWidth="360"/></StackPanel>
      </StackPanel>
    </Border>
    <TextBlock x:Name="aBy" FontWeight="SemiBold" HorizontalAlignment="Center" TextAlignment="Center" Margin="0,2,0,2"/>
    <TextBlock Text="{{T:about_license}}" FontSize="12" Foreground="{{C:Muted}}" HorizontalAlignment="Center" TextAlignment="Center"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,16,0,0">
      <Button x:Name="aGit" Style="{StaticResource Btn}" Visibility="Collapsed">
        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE71B;" Margin="0,0,7,0"/><TextBlock Text="{{T:about_github}}"/></StackPanel>
      </Button>
      <Button x:Name="aUpd" Style="{StaticResource Btn}" Visibility="Collapsed" ToolTip="{{T:upd_tip}}">
        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE896;" Margin="0,0,7,0"/><TextBlock Text="{{T:upd_check}}"/></StackPanel>
      </Button>
      <Button x:Name="aClose" Style="{StaticResource BtnPrimary}" Content="{{T:close}}" MinWidth="100" IsCancel="True" IsDefault="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@


# ======================================================================
#  تقرير الإقلاع / Boot report window
# ======================================================================
$script:BootXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="{{T:br_title}}" Width="680" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"
        FlowDirection="{{FLOW}}" FontFamily="Segoe UI" FontSize="13" Background="{{C:Bg}}" Foreground="{{C:Text}}" ShowInTaskbar="False"
        UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <Window.Resources>
{{RES}}
  </Window.Resources>
  <StackPanel Margin="22,20,22,18">
    <Border Style="{StaticResource Panel}">
      <StackPanel>
        <TextBlock x:Name="bLabel" Foreground="{{C:Muted}}"/>
        <TextBlock x:Name="bHero" FontSize="32" FontWeight="Bold" Margin="0,2,0,0" TextWrapping="Wrap"/>
        <TextBlock x:Name="bSub" Foreground="{{C:Muted}}" TextWrapping="Wrap" Margin="0,2,0,0"/>
        <StackPanel x:Name="bPlot" Margin="0,14,0,0">
          <DockPanel Margin="0,0,0,6">
            <StackPanel x:Name="bLegend" DockPanel.Dock="Right" Orientation="Horizontal">
              <Border Width="10" Height="10" CornerRadius="3" Background="{{C:NeuDot}}" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBlock Text="{{T:br_before}}" FontSize="12" Foreground="{{C:Muted}}" Margin="0,0,14,0"/>
              <Border Width="10" Height="10" CornerRadius="3" Background="{{C:Accent}}" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBlock Text="{{T:br_after}}" FontSize="12" Foreground="{{C:Muted}}"/>
            </StackPanel>
            <TextBlock x:Name="bPlotTitle" FontSize="12" Foreground="{{C:Muted}}"/>
          </DockPanel>
          <Canvas x:Name="bChart" Width="584" Height="160" HorizontalAlignment="Left"/>
        </StackPanel>
      </StackPanel>
    </Border>
    <Border Style="{StaticResource Panel}">
      <StackPanel>
        <DockPanel Margin="0,0,0,8">
          <Button x:Name="bSort" DockPanel.Dock="Right" Style="{StaticResource Btn}" Margin="0" Padding="10,5"><TextBlock Text="{{T:br_sort}}" FontSize="12"/></Button>
          <TextBlock Text="{{T:br_top}}" FontSize="14" FontWeight="SemiBold" VerticalAlignment="Center"/>
        </DockPanel>
        <TextBlock x:Name="bSave" TextWrapping="Wrap" Margin="0,0,0,8" Visibility="Collapsed"/>
        <TextBlock x:Name="bNone" Foreground="{{C:Muted}}" TextWrapping="Wrap" Visibility="Collapsed"/>
        <ItemsControl x:Name="bTop" Focusable="False">
          <ItemsControl.ItemTemplate>
            <DataTemplate>
              <Grid Margin="0,4">
                <Grid.ColumnDefinitions><ColumnDefinition Width="40"/><ColumnDefinition Width="190"/><ColumnDefinition Width="*"/><ColumnDefinition Width="176"/></Grid.ColumnDefinitions>
                <ContentControl Content="{Binding}" ContentTemplate="{StaticResource ItemIcon}" HorizontalAlignment="Left" Focusable="False"/>
                <TextBlock Grid.Column="1" Text="{Binding DisplayName}" FontWeight="SemiBold" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" FlowDirection="LeftToRight" TextAlignment="Left" Margin="0,0,10,0"/>
                <Border Grid.Column="2" Height="10" Width="{Binding ImpactBar}" CornerRadius="0,4,4,0" Background="{{C:Accent}}" HorizontalAlignment="Left" VerticalAlignment="Center"/>
                <StackPanel Grid.Column="3" VerticalAlignment="Center" ToolTip="{Binding ImpactTip}" Background="Transparent">
                  <TextBlock Text="{Binding DelayText}" FontWeight="SemiBold" FlowDirection="{{TFLOW}}" TextAlignment="{{TALIGN}}"/>
                  <TextBlock Text="{Binding ImpactDetail}" FontSize="11.5" Foreground="{{C:Muted}}" FlowDirection="{{TFLOW}}" TextAlignment="{{TALIGN}}"/>
                </StackPanel>
              </Grid>
            </DataTemplate>
          </ItemsControl.ItemTemplate>
        </ItemsControl>
      </StackPanel>
    </Border>
    <Border Style="{StaticResource Panel}">
      <StackPanel>
        <CheckBox x:Name="bMon" Style="{StaticResource Switch}" Content="{{T:set_mon}}" Margin="0" HorizontalAlignment="Left"/>
        <TextBlock Text="{{T:set_mon_d}}" FontSize="11.5" Foreground="{{C:Muted}}" TextWrapping="Wrap" Margin="46,2,0,0"/>
      </StackPanel>
    </Border>
    <Button x:Name="bClose" Style="{StaticResource BtnPrimary}" Content="{{T:close}}" MinWidth="110" HorizontalAlignment="Right" IsCancel="True" IsDefault="True"/>
  </StackPanel>
</Window>
'@

# ======================================================================
#  نافذة الرسائل / Message window
# ======================================================================
$script:MsgXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="{{T:app_title}}" Width="470" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"
        FlowDirection="{{FLOW}}" FontFamily="Segoe UI" FontSize="13.5" Background="{{C:Bg}}" Foreground="{{C:Text}}" ShowInTaskbar="False"
        UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <Window.Resources>
{{RES}}
  </Window.Resources>
  <StackPanel>
    <DockPanel Margin="22,22,24,20">
      <Border x:Name="mTile" DockPanel.Dock="Left" Width="42" Height="42" CornerRadius="21" VerticalAlignment="Top" Margin="0,0,16,0">
        <TextBlock x:Name="mIcon" Style="{StaticResource Ico}" FontSize="19"/>
      </Border>
      <TextBlock x:Name="mText" TextWrapping="Wrap" LineHeight="21" VerticalAlignment="Center"/>
    </DockPanel>
    <Border Background="{{C:Surface}}" BorderBrush="{{C:Border}}" BorderThickness="0,1,0,0" Padding="16,10">
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="mNo" Style="{StaticResource Btn}" MinWidth="96"/>
        <Button x:Name="mYes" Style="{StaticResource BtnPrimary}" MinWidth="96"/>
      </StackPanel>
    </Border>
  </StackPanel>
</Window>
'@

# ======================================================================
#  بناء النوافذ / Building windows
# ======================================================================
$script:SelfPath = $PSCommandPath

# حجم الخط: تُكبَّر المقاسات نفسها داخل التصميم بأرقام صحيحة، بدل تمديد الصورة النهائية، فيبقى النص حاداً كما في 100%
# Text size: the measurements in the layout are enlarged (to whole pixels) instead of stretching the finished picture,
# so text at 130% is exactly as sharp as at 100%
$script:SizeProps = 'FontSize|LineHeight|Width|Height|MinWidth|MinHeight|MaxWidth|MaxHeight|Margin|Padding|CornerRadius|RadiusX|RadiusY'
function Get-Px([double]$N) { if ($script:BuiltScale -eq 1) { return $N } return [Math]::Round($N * $script:BuiltScale, [MidpointRounding]::AwayFromZero) }
function ConvertTo-Scaled([string]$X) {
    if ($script:BuiltScale -eq 1) { return $X }
    $num = '(-?\d+(?:\.\d+)?(?:,-?\d+(?:\.\d+)?)*)'
    $f = { param($m)
        $v = foreach ($n in $m.Groups[2].Value.Split(',')) { $d = [double]::Parse($n, [Globalization.CultureInfo]::InvariantCulture); $r = Get-Px $d; if ($r -eq 0 -and $d -ne 0) { $r = [Math]::Sign($d) }; [string][int]$r }
        $m.Groups[1].Value + ($v -join ',') + '"'
    }
    $X = [regex]::Replace($X, '((?<![\w.])(?:' + $script:SizeProps + ')=")' + $num + '"', $f)
    return [regex]::Replace($X, '(Property="(?:' + $script:SizeProps + ')" Value=")' + $num + '"', $f)
}
$script:BuiltScale = 1.0
function Expand-Xaml([string]$X) {
    $X = ConvertTo-Scaled $X.Replace('{{RES}}', $script:XamlResources)
    $X = $X.Replace('{{LOGO64}}', (Get-LogoXaml (Get-Px 64)))
    $X = $X.Replace('{{SWATCHES}}', (Get-SwatchXaml))
    $X = $X.Replace('{{FLOW}}', 'LeftToRight')   # التخطيط ثابت من اليسار لليمين في اللغتين / the layout never flips
    $X = $X.Replace('{{TFLOW}}', $(if ($script:IsAr) { 'RightToLeft' } else { 'LeftToRight' }))
    $X = $X.Replace('{{TALIGN}}', $(if ($script:IsAr) { 'Right' } else { 'Left' }))
    $X = [regex]::Replace($X, '\{\{T:(\w+)\}\}', { param($m) [Security.SecurityElement]::Escape((T $m.Groups[1].Value)) })
    $X = [regex]::Replace($X, '\{\{C:(\w+)\}\}', { param($m) $script:C[$m.Groups[1].Value] })
    return $X
}
function ConvertTo-ColorRef([string]$Hex) {
    $c = [Windows.Media.ColorConverter]::ConvertFromString($Hex)
    return [int]($c.R -bor ([int]$c.G -shl 8) -bor ([int]$c.B -shl 16))
}
function New-AppIcon {
    try {
        $s = $script:BuiltScale; $script:BuiltScale = 1.0   # الأيقونة مقاسها ثابت / the icon has a fixed size
        try { $v = [Windows.Markup.XamlReader]::Parse((Expand-Xaml (Get-LogoXaml 64))) } finally { $script:BuiltScale = $s }
        $v.Measure((New-Object Windows.Size 64, 64)); $v.Arrange((New-Object Windows.Rect 0, 0, 64, 64)); $v.UpdateLayout()
        $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap 64, 64, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
        $bmp.Render($v); $bmp.Freeze()
        return $bmp
    } catch { return $null }
}
function New-XamlWindow([string]$X) {
    [xml]$xml = Expand-Xaml $X
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
    $dark = $script:IsDark; $cap = ConvertTo-ColorRef $script:C.Bg; $txt = ConvertTo-ColorRef $script:C.Text
    $w.Add_SourceInitialized({
        param($s, $e)
        $h = (New-Object Windows.Interop.WindowInteropHelper $s).Handle
        [BlNative]::SetDarkTitleBar($h, $dark)
        [BlNative]::SetCaptionColors($h, $cap, $txt)
    }.GetNewClosure())
    if (-not $script:AppIcon) { $script:AppIcon = New-AppIcon }
    if ($script:AppIcon) { $w.Icon = $script:AppIcon }
    return $w
}
# (اختبار) حفظ صورة للنافذة / (testing) save a picture of a window
function Save-Snapshot($Win, [string]$File) {
    for ($i = 0; $i -lt 2; $i++) { $Win.Dispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }
    $root = if ($Win -is [Windows.Window]) { [Windows.Media.VisualTreeHelper]::GetChild($Win, 0) } else { $Win }
    $f = 1.0; if ($env:BL_SNAP_SCALE) { [void][double]::TryParse($env:BL_SNAP_SCALE, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$f) }
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int][Math]::Ceiling($root.ActualWidth * $f)), ([int][Math]::Ceiling($root.ActualHeight * $f)), (96 * $f), (96 * $f), ([Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($root)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($File); try { $enc.Save($fs) } finally { $fs.Close() }
}

# ======================================================================
#  الإعدادات و«حول» / Settings & About dialogs
# ======================================================================
# إذا كانت النافذة أطول من الشاشة يظهر شريط تمرير / a window taller than the screen gets a scroll bar
function Set-DialogScale($Dlg) {
    $wa = [Windows.SystemParameters]::WorkArea
    $Dlg.Width = [Math]::Min($Dlg.Width, $wa.Width * 0.96); $Dlg.MaxHeight = $wa.Height * 0.96
    $c = $Dlg.Content; $Dlg.Content = $null
    $sv = New-Object Windows.Controls.ScrollViewer; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.HorizontalScrollBarVisibility = 'Disabled'; $sv.Focusable = $false
    $sv.Content = $c; $Dlg.Content = $sv
}
function Show-SettingsDialog {
    $dlg = New-XamlWindow $script:SettingsXaml
    $dlg.Owner = $script:window
    $names = @('sLangAr', 'sLangEn', 'sThLight', 'sThDark', 'sThMid', 'sThSys', 'sMon', 'sShowWin', 'sConfirm', 'sData', 'sClearMine', 'sCancel', 'sSave', 'sZ90', 'sZ100', 'sZ115', 'sZ130', 'sZ150')
    $names += @($script:Accents.Keys | ForEach-Object { "acc_$_" })
    $f = @{}; foreach ($n in $names) { $f[$n] = $dlg.FindName($n) }
    Set-DialogScale $dlg
    $zk = 'sZ' + [int][Math]::Round($script:Settings.Scale * 100)
    if ($f[$zk]) { $f[$zk].IsChecked = $true }   # حجم آخر (مثل 120%) يبقى كما هو / any other size (e.g. 120%) is kept
    $f.sLangAr.IsChecked = $script:IsAr; $f.sLangEn.IsChecked = -not $script:IsAr
    switch ($script:Settings.Theme) { 'light' { $f.sThLight.IsChecked = $true } 'dark' { $f.sThDark.IsChecked = $true } 'midnight' { $f.sThMid.IsChecked = $true } default { $f.sThSys.IsChecked = $true } }
    $f["acc_$($script:Settings.Accent)"].IsChecked = $true
    $f.sMon.IsChecked = [bool]$script:MonOn; $f.sShowWin.IsChecked = [bool]$script:Settings.ShowWin
    $f.sConfirm.IsChecked = [bool]$script:Settings.ConfirmEach
    $script:SettingsFields = $f; $script:SettingsDlg = $dlg
    $f.sData.Add_Click({ Start-Process (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"{0}"' -f $script:DataDir) })
    $f.sClearMine.Add_Click({
        $script:ActiveDialog = $script:SettingsDlg
        if ("$(Show-Msg (T 'set_clear_confirm') 'Question' 'YesNo')" -eq 'Yes') {
            if (-not $script:Demo) { Remove-JsonFile $script:MineFile }
            foreach ($it in $script:Items) { $it.IsMine = $false; $it.DisabledOn = $null }
            Update-View; Update-Details
        }
        $script:ActiveDialog = $null
    })
    $f.sCancel.Add_Click({ $script:SettingsDlg.Close() })
    $f.sSave.Add_Click({
        $f = $script:SettingsFields
        $newLang = if ($f.sLangEn.IsChecked) { 'en' } else { 'ar' }
        $newTheme = if ($f.sThLight.IsChecked) { 'light' } elseif ($f.sThDark.IsChecked) { 'dark' } elseif ($f.sThMid.IsChecked) { 'midnight' } else { 'system' }
        $newAcc = $script:Settings.Accent
        foreach ($k in $script:Accents.Keys) { if ($f["acc_$k"].IsChecked) { $newAcc = $k } }
        $reLang = ($newLang -ne $script:Settings.Language)
        $reTheme = ($newTheme -ne $script:Settings.Theme) -or ($newAcc -ne $script:Settings.Accent)
        $script:Settings.Language = $newLang; $script:Settings.Theme = $newTheme; $script:Settings.Accent = $newAcc
        $script:Settings.ShowWin = [bool]$f.sShowWin.IsChecked; $script:Settings.ConfirmEach = [bool]$f.sConfirm.IsChecked
        foreach ($z in 90, 100, 115, 130, 150) { if ($f["sZ$z"].IsChecked) { $script:Settings.Scale = $z / 100 } }
        Save-Settings
        $mon = [bool]$f.sMon.IsChecked
        $script:SettingsDlg.Close()
        [void](Set-Monitor $mon)
        if ($reLang -or $reTheme) {
            # تغيير اللون لا يعيد الفحص؛ تغيير اللغة يعيده لأن النصوص تتغير / a colour change reuses the scan, a language change rescans
            $script:RestartUI = $true; $script:KeepItems = -not $reLang; $script:window.Close()
        } else { $script:chkShowWin.IsChecked = $script:Settings.ShowWin; Set-UiScale $script:Settings.Scale; Update-View }
    })
    if ($Snapshot) { $dlg.Add_ContentRendered({ param($s, $e) Save-Snapshot $s $Snapshot; $s.Close() }) }
    [void]$dlg.ShowDialog()
}

# أعمدة: إقلاع واحد لكل عمود، رمادي قبل تغييراتك وملوّن بعدها / columns: one boot each, grey before your changes and coloured after
function Write-BootChart($Canvas, $Pts, $First) {
    $Canvas.Children.Clear(); $pts = @($Pts | Select-Object -Last 14); if (-not $pts.Count) { return }
    $w = $Canvas.Width; $h = $Canvas.Height; $top = Get-Px 24; $bot = Get-Px 22; $ph = $h - $top - $bot
    $max = ($pts.Sec | Measure-Object -Maximum).Maximum; $slot = [Math]::Min((Get-Px 64), $w / $pts.Count); $bw = [Math]::Round([Math]::Min((Get-Px 24), $slot - 2))
    $put = { param($el, $x, $y) [Windows.Controls.Canvas]::SetLeft($el, [Math]::Round($x)); [Windows.Controls.Canvas]::SetTop($el, [Math]::Round($y)); [void]$Canvas.Children.Add($el) }
    $text = { param($t, $cx, $y, $c) $b = New-Object Windows.Controls.TextBlock; $b.Text = $t; $b.FontSize = Get-Px 11; $b.Foreground = $script:C[$c]; $b.FlowDirection = 'LeftToRight'; $b.Width = Get-Px 90; $b.TextAlignment = 'Center'; & $put $b ($cx - (Get-Px 45)) $y }
    $line = New-Object Windows.Controls.Border; $line.Width = $slot * $pts.Count; $line.Height = 1; $line.Background = $script:C.Border2; & $put $line 0 ($h - $bot)
    $maxAt = 0; for ($i = 0; $i -lt $pts.Count; $i++) { if ($pts[$i].Sec -eq $max) { $maxAt = $i } }
    $mark = -1; if ($First) { for ($i = 1; $i -lt $pts.Count; $i++) { if ($pts[$i - 1].T -lt $First -and $pts[$i].T -ge $First) { $mark = $i } } }
    for ($i = 0; $i -lt $pts.Count; $i++) {
        $p = $pts[$i]; $cx = $slot * $i + $slot / 2; $bh = [Math]::Max(3, [Math]::Round($ph * $p.Sec / $max))
        $after = (-not $First -or $p.T -ge $First)
        $b = New-Object Windows.Controls.Border; $b.Width = $bw; $b.Height = $bh; $b.CornerRadius = New-Object Windows.CornerRadius 4, 4, 0, 0; $b.Background = $script:C[$(if ($after) { 'Accent' } else { 'NeuDot' })]
        & $put $b ($cx - $bw / 2) ($h - $bot - $bh)
        if ($i -in 0, $maxAt, ($pts.Count - 1) -or $pts.Count -le 10) { & $text $p.Sec.ToString('0', [Globalization.CultureInfo]::InvariantCulture) $cx ($h - $bot - $bh - (Get-Px 17)) 'Text' }
        if ($i -in 0, ($pts.Count - 1) -or ($i -eq $mark -and $i -gt 1 -and $i -lt $pts.Count - 2)) { & $text $p.T.ToString('MM/dd') $cx ($h - $bot + (Get-Px 4)) 'Muted' }
        # مساحة التلميح أكبر من العمود / the hover area is larger than the column
        $hit = New-Object Windows.Controls.Border; $hit.Width = $slot; $hit.Height = $h; $hit.Background = [Windows.Media.Brushes]::Transparent; $hit.ToolTip = $p.T.ToString('yyyy-MM-dd HH:mm') + '  •  ' + (Format-Seconds $p.Sec)
        [Windows.Controls.ToolTipService]::SetInitialShowDelay($hit, 100); & $put $hit ($slot * $i) 0
    }
    if ($mark -gt 0) {
        $l = New-Object Windows.Shapes.Line; $l.X1 = 0; $l.X2 = 0; $l.Y1 = 0; $l.Y2 = $h - $bot; $l.Stroke = $script:C.Muted; $l.StrokeThickness = 1; $l.StrokeDashArray = New-Object Windows.Media.DoubleCollection (, [double[]](3, 3)); $l.IsHitTestVisible = $false; & $put $l ($slot * $mark) 0
        $t = New-Object Windows.Controls.TextBlock; $t.Text = T 'br_mark'; $t.FontSize = Get-Px 11; $t.Foreground = $script:C.Muted; $t.IsHitTestVisible = $false; & $put $t ($slot * $mark + (Get-Px 6)) (-(Get-Px 2))
    }
}
function Show-BootDialog {
    $dlg = New-XamlWindow $script:BootXaml; $dlg.Owner = $script:window
    $b = $script:Boot; $c = $b.Cmp; $g = { param($n) $dlg.FindName($n) }
    $fmt = { param($s) Format-Seconds ([double]$s) }
    $hero = ''; $sub = ''
    switch ($c.State) {
        'faster'   { $hero = (T 'br_faster') -f (& $fmt $c.Diff); (& $g 'bHero').Foreground = $script:C.CritFg }
        'slower'   { $hero = (T 'br_slower') -f (& $fmt (-$c.Diff)) }
        'same'     { $hero = T 'br_same' }
        'wait'     { $hero = T 'br_wait'; $sub = T 'br_wait_s' }
        default    { if ($b.Last) { $hero = & $fmt $b.Last; $sub = T $(if ($c.State -eq 'nobefore') { 'br_nobefore' } else { 'br_nochange' }) } else { $hero = T 'br_empty'; $sub = T $(if ($script:MonOn) { 'br_empty_on' } else { 'br_empty_off' }) } }
    }
    if ($c.State -in 'faster', 'slower', 'same') {
        $sub = (T 'br_detail') -f (& $fmt $c.Before), (& $fmt $c.After), $c.Pct, $c.NB, $c.NA
        if ($c.NB -lt 2 -or $c.NA -lt 2) { $sub += ' ' + (T 'br_early') }
    }
    (& $g 'bLabel').Text = T $(if ($c.State -in 'faster', 'slower', 'same') { 'br_since' } elseif ($b.Last) { 'boot_last' } else { 'nav_boot' })
    (& $g 'bHero').Text = $hero; (& $g 'bSub').Text = $sub
    if ($b.Pts.Count) {
        (& $g 'bPlotTitle').Text = T $(if ($b.Src -eq 'own') { 'br_plot_own' } else { 'br_plot_win' })
        $hasB = [bool]($c.First -and @($b.Pts | Where-Object { $_.T -lt $c.First }).Count); (& $g 'bLegend').Visibility = if ($hasB) { 'Visible' } else { 'Collapsed' }
        Write-BootChart (& $g 'bChart') $b.Pts $(if ($hasB) { $c.First } else { $null })
    } else { (& $g 'bPlot').Visibility = 'Collapsed' }
    $top = @($script:Items | Where-Object { $_.Active -and $_.ImpactScore -ge 0.05 } | Sort-Object ImpactScore -Descending | Select-Object -First 5)
    foreach ($t in $top) { $t.ImpactBar = [Math]::Max(3, [Math]::Round((Get-Px 160) * $t.ImpactScore / $top[0].ImpactScore)) }
    (& $g 'bTop').ItemsSource = $top
    $save = Get-Savings @($script:Items | Where-Object { $_.CatKey -in 'disable', 'suspicious' })
    $used = Get-Savings $script:Items
    if ($save -lt 0.5 -and $used -gt 0) { $x = & $g 'bSave'; $x.Text = (T 'dly_rest') -f (Format-Delay $used), (Format-Seconds $script:BootReady); $x.Visibility = 'Visible' }
    if ($save -ge 0.5) { $x = & $g 'bSave'; $x.Text = (T 'dly_save') -f (Format-Delay $save), (Format-Seconds $script:BootReady); $x.Visibility = 'Visible' }
    if (-not $top.Count) { (& $g 'bNone').Text = T $(if ($script:MonOn) { 'br_none_on' } else { 'br_none_off' }); (& $g 'bNone').Visibility = 'Visible'; (& $g 'bSort').Visibility = 'Collapsed' }
    $script:BootDlg = $dlg
    (& $g 'bMon').IsChecked = [bool]$script:MonOn
    (& $g 'bMon').Add_Click({ param($s, $e) $script:ActiveDialog = $script:BootDlg; try { [void](Set-Monitor ([bool]$s.IsChecked)) } finally { $script:ActiveDialog = $null }; $s.IsChecked = [bool]$script:MonOn })
    (& $g 'bSort').Add_Click({ $script:BootDlg.Close(); $script:tabAll.IsChecked = $true; $script:rbAll.IsChecked = $true; $script:CatFilter = ''; Update-View; Set-ImpactSort; if ($script:View.MoveCurrentToFirst()) { $script:grid.ScrollIntoView($script:View.CurrentItem) } })
    (& $g 'bClose').Add_Click({ $script:BootDlg.Close() })
    Set-DialogScale $dlg
    if ($Snapshot) { $dlg.Add_ContentRendered({ param($s, $e) Save-Snapshot $s $Snapshot; $s.Close() }) }
    [void]$dlg.ShowDialog()
}

function Show-AboutDialog {
    $dlg = New-XamlWindow $script:AboutXaml
    $dlg.Owner = $script:window
    Set-DialogScale $dlg
    $dlg.FindName('aVer').Text = (T 'about_ver') -f $script:Version
    $dlg.FindName('aBy').Text = (T 'about_by') -f $script:Author
    $git = $dlg.FindName('aGit')
    if ($script:RepoUrl -match '^https://github\.com/[\w.-]+/[\w.-]+/?$') {
        $git.Visibility = 'Visible'
        $git.Add_Click({ Open-Unelevated $script:RepoUrl })
        $upd = $dlg.FindName('aUpd'); $upd.Visibility = 'Visible'
        $upd.Add_Click({ Open-Unelevated ($script:RepoUrl.TrimEnd('/') + '/releases/latest') })
    }
    $script:AboutDlg = $dlg
    $dlg.FindName('aClose').Add_Click({ $script:AboutDlg.Close() })
    if ($Snapshot) { $dlg.Add_ContentRendered({ param($s, $e) Save-Snapshot $s $Snapshot; $s.Close() }) }
    [void]$dlg.ShowDialog()
}

# ======================================================================
#  منطق الواجهة / UI logic
# ======================================================================
$script:CardMap = [ordered]@{
    suspicious = @('cardSusp', 'cntSusp', 'subSusp', 'SuspFg'); disable = @('cardDisable', 'cntDisable', 'subDisable', 'DisFg')
    optional = @('cardOptional', 'cntOptional', 'subOptional', 'OptFg'); critical = @('cardCritical', 'cntCritical', 'subCritical', 'CritFg')
    neutral = @('cardNeutral', 'cntNeutral', 'subNeutral', 'NeuFg')
}
$script:CatColor = @{ suspicious = 'Susp'; disable = 'Dis'; optional = 'Opt'; critical = 'Crit'; neutral = 'Neu' }

function Get-BaseItems {
    switch ($script:ViewMode) {
        'mine' { return @($script:Items | Where-Object { $_.IsMine }) }
        'new'  { return @($script:Items | Where-Object { $_.IsNew }) }
        default { return @($script:Items) }
    }
}

# كم عنصراً محدداً؟ يظهر على زر التطبيق / how many items are ticked? shown on the Apply button
function Update-Selection {
    if (-not $script:Items) { return }
    $sel = @($script:Items | Where-Object { $_.Selected }); $n = $sel.Count
    # التوفير المتوقع يظهر أثناء التحديد / the expected saving shows while you tick items
    $save = if ($script:ViewMode -ne 'mine') { Get-Savings $sel } else { 0 }
    $script:lblCount.Text = if ($save -ge 0.1) { (T 'sel_save') -f $n, (Format-Delay $save) } else { $script:CountText }
    $script:lblCount.Foreground = if ($save -ge 0.1) { $script:C.CritFg } else { $script:C.Muted }
    $script:applyCount.Text = "$n"
    $script:applyBadge.Visibility = if ($n) { 'Visible' } else { 'Collapsed' }
    $script:btnApply.IsEnabled = ($n -gt 0); $script:btnClearSel.IsEnabled = ($n -gt 0)
}

function Update-Counts {
    $base = Get-BaseItems
    foreach ($k in $script:CardMap.Keys) {
        $g = @($base | Where-Object { $_.CatKey -eq $k })
        $script:window.FindName($script:CardMap[$k][1]).Text = $g.Count
        $script:window.FindName($script:CardMap[$k][2]).Text = (T 'card_sub') -f @($g | Where-Object { $_.Active }).Count
    }
    # ملخص مفيد بدل جملة ثابتة: كم عنصراً يمكن إيقافه وكم يستهلك الآن / a useful summary: how much can be turned off, and what it uses now
    if ($script:ViewMode -eq 'all') {
        $rec = @($script:Items | Where-Object { $_.Active -and $_.CatKey -in 'disable', 'suspicious' })
        $mb = [Math]::Round([double]($rec | Measure-Object MemoryMB -Sum).Sum)
        $save = Get-Savings $rec
        $script:pageSub.Text = if (-not $rec.Count) { T 'sum_clean' } elseif ($save -ge 0.5) { (T 'sum_save') -f $rec.Count, (Format-Delay $save) } elseif ($mb -ge 1) { (T 'sum_mem') -f $rec.Count, $mb } else { (T 'sum_some') -f $rec.Count }
    }
    Update-Selection
    $all = @($script:Items)
    $script:cntAll.Text = $all.Count
    $script:cntMine.Text = @($all | Where-Object { $_.IsMine }).Count
    $nNew = @($all | Where-Object { $_.IsNew }).Count
    $script:cntNew.Text = $nNew
    $script:badgeNew.Background = if ($nNew) { $script:C.NewBg } else { $script:C.Surface2 }
    $script:cntNew.Foreground = if ($nNew) { $script:C.NewFg } else { $script:C.Muted }
}

function Update-View {
    if (-not $script:View) { return }
    $script:View.Refresh()
    $shown = 0; foreach ($x in $script:View) { $shown++ }
    $base = @(Get-BaseItems).Count
    $txt = (T 'showing') -f $shown, $base
    if ($script:CatFilter) { $txt += (T 'filter_cat') -f $script:CatText[$script:CatFilter] }
    $script:CountText = $txt; $script:lblCount.Text = $txt
    foreach ($k in $script:CardMap.Keys) {
        $on = ($k -eq $script:CatFilter); $card = $script:window.FindName($script:CardMap[$k][0]); $fg = $script:C[$script:CardMap[$k][3]]
        $card.BorderBrush = if ($on) { $fg } else { $script:C.Border }
        $card.Background = if ($on) { Get-MixedColor $script:C.Surface $fg 0.07 } else { $script:C.Surface }
    }
    $q = "$($script:txtSearch.Text)".Trim()
    $e = $null
    if ($base -eq 0 -and $script:ViewMode -eq 'mine') { $e = @(0xE72E, (T 'empty_mine_t'), (T 'mine_empty')) }
    elseif ($base -eq 0 -and $script:ViewMode -eq 'new') { $e = @(0xE734, (T 'empty_new_t'), $(if ($script:FirstScan) { T 'new_first' } else { T 'new_empty' })) }
    elseif ($shown -eq 0) { $e = @(0xE721, (T 'empty_search_t'), $(if ($q) { T 'empty_search' } else { '' })) }
    if ($e) {
        $script:emptyIcon.Text = [string][char]$e[0]; $script:emptyTitle.Text = $e[1]; $script:emptyText.Text = $e[2]
        $script:emptyState.Visibility = 'Visible'
    } else { $script:emptyState.Visibility = 'Collapsed' }
    # نقطة على زر «تصفية» إذا كان فيه فلتر مفعّل / a dot on the Filters button when a filter is on
    $on = $script:chkActiveOnly.IsChecked -or $script:chkExpert.IsChecked -or ($script:ViewMode -eq 'all' -and $script:chkShowWin.IsChecked)
    $script:filtersDot.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
    Update-Counts
}

$script:FilterPredicate = [Predicate[object]] {
    param($o)
    if ($script:ViewMode -eq 'mine' -and -not $o.IsMine) { return $false }
    if ($script:ViewMode -eq 'new' -and -not $o.IsNew) { return $false }
    if ($script:rbSvc.IsChecked -and $o.Kind -ne 'service') { return $false }
    if ($script:rbStartup.IsChecked -and $o.Kind -ne 'startup') { return $false }
    if ($script:rbTask.IsChecked -and $o.Kind -ne 'task') { return $false }
    $cat = $script:CatFilter
    if ($cat -and $o.CatKey -ne $cat) { return $false }
    if (-not $cat -and $script:ViewMode -eq 'all' -and -not $script:chkShowWin.IsChecked -and $o.Kind -eq 'service' -and $o.IsWindows -and $o.CatKey -eq 'neutral') { return $false }
    if ($script:chkActiveOnly.IsChecked -and -not $o.Active) { return $false }
    $q = "$($script:txtSearch.Text)".Trim()
    if ($q) {
        $hay = "$($o.DisplayName) $($o.Name) $($o.Publisher) $($o.Path) $($o.Description) $($o.DisabledOn) $($o.CatText)"
        if ($hay.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -lt 0) { return $false }
    }
    return $true
}

function Set-ViewMode([string]$Mode) {
    if ($Mode -notin 'all', 'mine', 'new') { $Mode = 'all' }
    $script:ViewMode = $Mode
    $mine = ($Mode -eq 'mine')
    $dateCol = $script:grid.Columns | Where-Object { $_.SortMemberPath -eq 'DisabledOn' } | Select-Object -First 1
    if ($dateCol) { $dateCol.Visibility = if ($mine) { 'Visible' } else { 'Collapsed' } }
    $script:pageTitle.Text = T "view_$Mode"
    $script:pageSub.Text = (T "page_$($Mode)_sub") -f $script:NewDays
    $script:applyText.Text = if ($mine) { T 'apply_mine' } else { T 'apply' }
    $script:applyIcon.Text = if ($mine) { [string][char]0xE7A7 } else { [string][char]0xECE4 }
    $script:btnApply.Style = $script:window.FindResource($(if ($mine) { 'BtnMine' } else { 'BtnDanger' }))
    $script:selRecText.Text = if ($mine) { T 'sel_all' } else { T 'sel_rec' }
    $script:chkShowWin.IsEnabled = ($Mode -eq 'all')
    Update-MonitorStrip
    Update-Density
    if ($script:View) {
        foreach ($c in $script:grid.Columns) { $c.SortDirection = $null }
        $sd = $script:View.SortDescriptions; $sd.Clear()
        $add = { param($p, $d) $sd.Add((New-Object System.ComponentModel.SortDescription -ArgumentList $p, ([ComponentModel.ListSortDirection]::$d))) }
        if ($mine) { & $add 'DisabledOn' 'Descending' }
        if ($Mode -eq 'new') { & $add 'NewSince' 'Descending' }
        & $add 'SortOrder' 'Ascending'; & $add 'Kind' 'Descending'; & $add 'DisplayName' 'Ascending'
    }
    Update-View
}

function Set-ImpactSort {
    foreach ($c in $script:grid.Columns) { $c.SortDirection = if ($c.SortMemberPath -eq 'ImpactSort') { [ComponentModel.ListSortDirection]::Descending } else { $null } }
    $sd = $script:View.SortDescriptions; $sd.Clear(); $sd.Add((New-Object System.ComponentModel.SortDescription -ArgumentList 'ImpactSort', ([ComponentModel.ListSortDirection]::Descending)))
}
function Bind-Items {
    $script:grid.ItemsSource = $script:Items
    $script:View = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Items)
    $script:View.Filter = $script:FilterPredicate
    Set-ViewMode $script:ViewMode
}

function Start-Rescan {
    $script:window.Cursor = [Windows.Input.Cursors]::Wait
    $script:scanProgress.Value = 0; $script:scanOverlay.Visibility = 'Visible'
    try {
        Initialize-Rules
        $list = Invoke-Scan
        Set-Status (T 'scan_title') 100
        $script:Items = New-Object 'System.Collections.ObjectModel.ObservableCollection[BlItem]'
        foreach ($i in $list) { $script:Items.Add($i) }
        Bind-Items
        $pending = @(Get-UndoList (Read-ChangeLog)).Count
        $nNew = @($list | Where-Object { $_.IsNew }).Count
        $msg = (T 'scan_done') -f @($list | Where-Object Kind -eq 'service').Count, @($list | Where-Object Kind -eq 'startup').Count, @($list | Where-Object Kind -eq 'task').Count
        if ($nNew) { $msg += (T 'scan_new') -f $nNew }
        if ($pending) { $msg += (T 'scan_pending') -f $pending }
        $script:scanOverlay.Visibility = 'Collapsed'
        Set-Status $msg
    } catch {
        $script:scanOverlay.Visibility = 'Collapsed'
        Show-Msg ((T 'scan_err') + "`n" + $_.Exception.Message) 'Error' | Out-Null
    } finally { $script:scanOverlay.Visibility = 'Collapsed'; $script:window.Cursor = $null }
}

function Update-Details {
    $it = $script:grid.SelectedItem
    if (-not $it) { $script:details.Visibility = 'Collapsed'; $script:detailsHint.Visibility = 'Visible'; return }
    $script:details.Visibility = 'Visible'; $script:detailsHint.Visibility = 'Collapsed'
    $cc = $script:CatColor["$($it.CatKey)"]; if (-not $cc) { $cc = 'Neu' }
    $script:dCatPill.Background = $script:C["$($cc)Bg"]; $script:dCatText.Foreground = $script:C["$($cc)Fg"]; $script:dCatDot.Fill = $script:C["$($cc)Dot"]
    $script:dCatText.Text = $it.CatText
    $vis = { param($b) if ($b) { 'Visible' } else { 'Collapsed' } }
    $script:mineBadge.Visibility = & $vis $it.IsMine
    $script:dImpact.Visibility = & $vis ([bool]$it.ImpactKey -and -not $script:LowMode)
    if ($it.ImpactKey) { $script:dImpact.Text = if ($it.Delay -ge 0) { (T 'dly_line') -f $it.DelayText, (Format-Seconds $script:BootReady), $it.ImpactDetail } else { (T 'imp_line') -f $it.ImpactText, $it.ImpactDetail, $script:ImpactWhen } }
    if ($it.IsMine) { $script:mineText.Text = (T 'mine_badge') -f $it.DisabledOn }
    $script:newBadge.Visibility = & $vis $it.IsNew
    if ($it.IsNew) { $script:newText.Text = $it.NewNote }
    # الوصف قد يكون بلغة النظام / the description comes in the system's language
    $ar = ("$($it.Description)" -match '[؀-ۿ]')
    $script:descText.FlowDirection = if ($ar) { 'RightToLeft' } else { 'LeftToRight' }
    $script:descText.TextAlignment = if ($ar) { 'Right' } else { 'Left' }
    $script:descText.Visibility = & $vis (([bool]"$($it.Description)".Trim()) -and "$($script:descText.Tag)" -ne 'Collapsed')
    $svc = ($it.Kind -eq 'service')
    $script:btnRevert.Visibility = & $vis $it.IsMine
    $script:btnEnable.Visibility = & $vis ((-not $svc) -and -not $it.IsMine)
    foreach ($b in @($script:btnManual, $script:btnAuto, $script:btnStop, $script:btnStart)) { $b.Visibility = & $vis $svc }
    $script:btnDisable.Visibility = 'Visible'; $script:btnDisable.IsEnabled = $it.Active
    $script:btnEnable.IsEnabled  = -not $it.Active
    $script:btnStop.IsEnabled    = ($it.RawStatus -eq 'Running')
    $script:btnStart.IsEnabled   = ($it.RawStatus -ne 'Running' -and $it.Active)
    $script:btnManual.IsEnabled  = ($it.RawStartMode -ne 'Manual')
    $script:btnAuto.IsEnabled    = ($it.RawStartMode -notlike '*Auto')
    # في الوضع الضيق تُخفى الأزرار غير المتاحة الآن / when space is tight, buttons that can't be used now are hidden
    if ($script:LowMode) { foreach ($b in $script:btnDisable, $script:btnEnable, $script:btnManual, $script:btnAuto, $script:btnStop, $script:btnStart) { if (-not $b.IsEnabled) { $b.Visibility = 'Collapsed' } } }
    $hasFile = Test-SafeFile "$($it.Path)"
    $script:btnOpen.IsEnabled = $hasFile
    $script:btnVT.IsEnabled = $hasFile
}

function Invoke-SelectedAction([string]$Action, [string]$Label) {
    $it = $script:grid.SelectedItem
    if (-not $it) { return }
    try {
        $harmful = $Action -in @('disable', 'stop', 'manual')
        if ($harmful -and $it.CatKey -eq 'critical' -and $script:chkExpert.IsChecked) {
            if ("$(Show-Msg ((T 'm_crit_confirm') -f $it.DisplayName, $it.Reason) 'Warning' 'YesNo')" -ne 'Yes') { return }
        } elseif ($harmful -and $script:Settings.ConfirmEach) {
            if ("$(Show-Msg ((T 'm_confirm_each') -f $it.DisplayName, $Label.Trim()) 'Question' 'YesNo')" -ne 'Yes') { return }
        }
        $script:window.Cursor = [Windows.Input.Cursors]::Wait
        try { $r = Invoke-ItemAction $it $Action } finally { $script:window.Cursor = $null }
        if ($r -eq 'blocked') { Show-Msg ((T 'm_crit_blocked') -f $it.DisplayName, $it.Reason) 'Warning' | Out-Null; return }
        $msgKey = if ($Action -in @('disable', 'manual')) { 'm_done' } else { 'm_done_plain' }
        $msg = (T $msgKey) -f $it.DisplayName, $it.StartMode
        if ($script:Demo) { $msg += '  •  ' + (T 'm_demo') }
        Set-Status $msg
    } catch {
        Show-Msg ((T 'm_action_failed') -f $it.DisplayName, $_.Exception.Message) 'Error' | Out-Null
    }
    Update-View; Update-Details
}

function Invoke-BulkApply {
    if ($script:ViewMode -eq 'mine') {
        $sel = @($script:Items | Where-Object { $_.Selected -and $_.IsMine })
        if (-not $sel.Count) { Show-Msg (T 'm_bulk_none') | Out-Null; return }
        $names = ($sel | Select-Object -First 15 | ForEach-Object { '• ' + $_.DisplayName + '  (' + $_.KindText + ')' }) -join "`n"
        if ($sel.Count -gt 15) { $names += (T 'm_bulk_more') -f ($sel.Count - 15) }
        if ("$(Show-Msg ((T 'm_mine_confirm') -f $sel.Count, $names) 'Question' 'YesNo')" -ne 'Yes') { return }
        $todo = @($sel | ForEach-Object { @{ It = $_; Act = 'revert' } })
    } else {
        $sel = @($script:Items | Where-Object { $_.Selected -and $_.Active })
        if (-not $sel.Count) { Show-Msg (T 'm_bulk_none') | Out-Null; return }
        $crit = @($sel | Where-Object { $_.CatKey -eq 'critical' })
        if ($crit.Count -and -not $script:chkExpert.IsChecked) {
            $sel = @($sel | Where-Object { $_.CatKey -ne 'critical' })
            if (-not $sel.Count) { Show-Msg (T 'm_bulk_allcrit') 'Warning' | Out-Null; return }
        }
        $names = ($sel | Select-Object -First 15 | ForEach-Object { '• ' + $_.DisplayName + '  (' + $_.KindText + ')' }) -join "`n"
        if ($sel.Count -gt 15) { $names += (T 'm_bulk_more') -f ($sel.Count - 15) }
        $note = T 'm_bulk_note'
        if ($crit.Count -and -not $script:chkExpert.IsChecked) { $note += (T 'm_bulk_excluded') -f $crit.Count }
        if ("$(Show-Msg ((T 'm_bulk_confirm') -f $sel.Count, $names, $note) 'Question' 'YesNo')" -ne 'Yes') { return }
        $todo = @($sel | ForEach-Object { $a = 'disable'; if ($_.Kind -eq 'service' -and $_.CatKey -notin @('disable', 'suspicious')) { $a = 'manual' }; @{ It = $_; Act = $a } })
    }
    $ok = 0; $fail = New-Object System.Collections.Generic.List[string]; $i = 0
    foreach ($t in $todo) {
        $it = $t.It; $i++
        Set-Status ((T 'm_bulk_progress') -f $i, $todo.Count, $it.DisplayName)
        try {
            if ((Invoke-ItemAction $it $t.Act) -eq 'ok') { $ok++; $it.Selected = $false } else { $fail.Add("• $($it.DisplayName): $(T 'm_protected')") }
        } catch { $fail.Add("• $($it.DisplayName): $($_.Exception.Message)") }
    }
    Update-View; Update-Details
    $msg = (T 'm_bulk_done') -f $ok
    if ($fail.Count) { $msg += (T 'm_bulk_failed') -f $fail.Count, (($fail | Select-Object -First 10) -join "`n") }
    if ($script:Demo) { $msg += "`n`n" + (T 'm_demo') } else { $msg += T 'm_bulk_reboot' }
    Show-Msg $msg | Out-Null
    Set-Status ((T 'm_bulk_status') -f $ok)
}

function New-RestorePoint {
    if ($script:Demo) { Show-Msg (T 'm_demo') | Out-Null; return }
    if (-not $script:IsAdmin) { Show-Msg (T 'm_rp_admin') 'Warning' | Out-Null; return }
    Set-Status (T 'm_rp_working')
    $script:window.Cursor = [Windows.Input.Cursors]::Wait
    try {
        Checkpoint-Computer -Description 'BootLens' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop -WarningVariable w -WarningAction SilentlyContinue
        if ($w) { Show-Msg ((T 'm_rp_note') -f ($w -join "`n")) 'Warning' | Out-Null } else { Show-Msg (T 'm_rp_ok') | Out-Null }
        Set-Status (T 'ready')
    } catch {
        Show-Msg ((T 'm_rp_fail') -f $_.Exception.Message) 'Warning' | Out-Null
        Set-Status (T 'm_rp_fail_status')
    } finally { $script:window.Cursor = $null }
}

function Set-UiScale([double]$F, [switch]$Save, [switch]$Now) {
    $F = [Math]::Round([Math]::Min(1.6, [Math]::Max(0.8, $F)), 2)
    $script:Settings.Scale = $F
    $script:zoomText.Text = '{0}%' -f [int][Math]::Round($F * 100)
    if ($Save) { Save-Settings; Set-Status ((T 'zoom_status') -f [int][Math]::Round($F * 100)) }
    if ($F -eq $script:BuiltScale) { if ($script:ZoomTimer) { $script:ZoomTimer.Stop() }; Update-Density; return }
    if ($Now) { Update-UiSize; return }
    # مهلة قصيرة، فعدة نقرات أو لفّات متتالية تُطبَّق مرة واحدة / a short delay, so several clicks or wheel steps are applied once
    if (-not $script:ZoomTimer) {
        $script:ZoomTimer = New-Object Windows.Threading.DispatcherTimer; $script:ZoomTimer.Interval = [TimeSpan]::FromMilliseconds(180)
        $script:ZoomTimer.Add_Tick({ if ($script:scanOverlay.Visibility -eq 'Visible') { return }; $script:ZoomTimer.Stop(); Update-UiSize })
    }
    $script:ZoomTimer.Stop(); $script:ZoomTimer.Start()
}
# يعيد بناء محتوى النافذة بالمقاس الجديد في مكانها، مع بقاء كل شيء كما كان / rebuilds the window's content at the new size, in place, keeping everything as it was
function Update-UiSize {
    $w = $script:window
    $k = @{
        Search = $script:txtSearch.Text; Kind = @('rbAll', 'rbSvc', 'rbStartup', 'rbTask' | Where-Object { (Get-Variable $_ -Scope Script -ValueOnly).IsChecked })[0]
        Active = $script:chkActiveOnly.IsChecked; Win = $script:chkShowWin.IsChecked; Expert = $script:chkExpert.IsChecked
        Sel = $script:grid.SelectedItem; Status = $script:statusText.Text
    }
    $script:BuiltScale = [double]$script:Settings.Scale
    $n = New-XamlWindow $script:Xaml
    $view = $script:View; $script:View = $null
    $script:popFilters.IsOpen = $false; $script:grid.ItemsSource = $null
    $c = $n.Content; $n.Content = $null
    $w.Resources = $n.Resources; $w.FontSize = $n.FontSize
    [Windows.NameScope]::SetNameScope($w, [Windows.NameScope]::GetNameScope($n))
    $w.Content = $c; $n.Close()
    Connect-Ui
    $script:txtSearch.Text = $k.Search; (Get-Variable $k.Kind -Scope Script -ValueOnly).IsChecked = $true
    $script:chkActiveOnly.IsChecked = $k.Active; $script:chkShowWin.IsChecked = $k.Win; $script:chkExpert.IsChecked = $k.Expert
    if ($script:Items) {
        Bind-Items
        if ($k.Sel) { $script:grid.SelectedItem = $k.Sel; if ($script:grid.SelectedItem) { $script:grid.UpdateLayout(); $script:grid.ScrollIntoView($k.Sel) } }
    }
    $script:statusText.Text = $k.Status
    Show-BootInfo
    Update-Density
}

# في النوافذ القصيرة تُخفى الأسطر الثانوية ليبقى للجدول مكان / on short windows secondary lines hide so the table keeps its room
function Update-Density {
    if (-not $script:window -or $script:window.ActualHeight -le 0) { return }
    $h = $script:window.ActualHeight / [Math]::Max(0.5, $script:BuiltScale)
    $vis = if ($h -lt 820) { 'Collapsed' } else { 'Visible' }
    $script:pageSub.Visibility = $vis
    # ترتيب مدمج للنوافذ الصغيرة أو الخط الكبير، حتى يبقى الجدول ظاهراً دائماً / compact layout for small windows or large text, so the table always stays visible
    $w = $script:window.ActualWidth / [Math]::Max(0.5, $script:BuiltScale)
    $narrow = ($w -lt 1180); $low = ($h -lt 660); $lowChanged = ($low -ne [bool]$script:LowMode); $script:LowMode = $low
    $hide = { param($b) if ($b) { 'Collapsed' } else { 'Visible' } }
    $script:colSide.Width = New-Object Windows.GridLength (Get-Px $(if ($narrow) { 218 } else { 238 }))
    $script:txtSearch.Width = Get-Px $(if ($narrow) { 200 } else { 270 })
    $script:btnGoogle.Visibility = & $hide $narrow; $script:sepGoogle.Visibility = & $hide $narrow
    $script:dPub.Visibility = & $hide $narrow
    foreach ($k in $script:CardMap.Keys) { $script:window.FindName($script:CardMap[$k][0]).Content.Children[0].Visibility = & $hide $narrow }
    # في أضيق الحالات تكفي التفاصيل بالاسم والسبب والأزرار (والباقي يظهر بتصغير الخط) / when space is really tight, details keep only the name, reason and buttons
    $script:dInfo.Visibility = & $hide $low
    $script:dReason.TextWrapping = if ($low) { 'NoWrap' } else { 'Wrap' }
    $script:dName.MaxWidth = if ($low) { Get-Px 150 } elseif ($narrow) { Get-Px 210 } else { [double]::PositiveInfinity }
    foreach ($x in $script:dCatPill, $script:mineBadge, $script:newBadge) { $x.MaxHeight = if ($low) { 0 } else { [double]::PositiveInfinity } }   # تظهر أصلاً في الجدول / the table already shows them
    $cols = @{}; foreach ($c in $script:grid.Columns) { $cols["$($c.SortMemberPath)"] = $c }
    $mine = ($script:ViewMode -eq 'mine'); $room = $w - $(if ($narrow) { 218 } else { 238 }) - 56
    $tight = ($room -lt $(if ($mine) { 944 } else { 918 })); $state = "$tight|$mine|$($room -lt 796)"
    if ($state -ne $script:ColState) {   # فقط عند التبديل، حتى لا نغيّر عرضاً ضبطه المستخدم / only when switching, to respect widths the user dragged
        $cols['DisplayName'].Width = Get-Px $(if ($tight) { 236 } else { 290 })
        $cols['ImpactSort'].Visibility = & $hide ($mine -or $room -lt 796)
        $script:grid.Columns[$script:grid.Columns.Count - 1].MinWidth = Get-Px $(if ($tight) { 90 } else { 150 })
        $script:ColState = $state
    }
    $script:descText.Tag = $vis
    if ($vis -eq 'Collapsed') { $script:descText.Visibility = 'Collapsed'; if ($lowChanged -and $script:grid.SelectedItem) { Update-Details } }
    elseif ($script:grid.SelectedItem) { Update-Details }
}

# المسارات تأتي من السجل والخدمات، فلا يُمرَّر إلا مسار ملف حقيقي بلا علامات تنصيص
# Paths come from the registry/services: only a real, quote-free file path is ever passed on
function Test-SafeFile([string]$Path) {
    return [bool]((Test-LocalPath $Path) -and (Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction SilentlyContinue))
}
# المتصفح لا يُفتح أبداً بصلاحيات المسؤول: يمرّر عبر مستكشف ويندوز / the browser never inherits administrator rights: it is opened through Explorer
function Open-Unelevated([string]$Target) {
    if ($Target -notmatch '^https://[^"\s]+$' -and -not (Test-SafeFile $Target)) { return }
    if ($script:IsAdmin) { Start-Process (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"{0}"' -f $Target) } else { Start-Process $Target }
}
function Open-FileLocation($It) {
    if (-not $It -or -not (Test-SafeFile "$($It.Path)")) { return }
    Start-Process (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('/select,"{0}"' -f $It.Path)
}
function Search-Google([string]$Term) {
    $Term = "$Term".Trim()
    if (-not $Term) { return }
    Open-Unelevated ('https://www.google.com/search?q=' + [uri]::EscapeDataString(((T 'g_query') -f $Term)))
}
function Get-ItemSearchTerm($It) {
    if (-not $It) { return '' }
    if ($It.Kind -eq 'service') { return "$($It.DisplayName) ($($It.Name))" }
    $exe = if ($It.Path) { [IO.Path]::GetFileName($It.Path) } else { '' }
    if ($exe -and $exe -ne $It.DisplayName) { return "$($It.DisplayName) $exe" }
    return $It.DisplayName
}
# يُرسل البصمة (SHA-256) فقط وليس الملف / only the SHA-256 hash leaves the PC, never the file
function Open-VirusTotal($It) {
    if (-not $It) { return }
    if (-not (Test-SafeFile "$($It.Path)")) { Show-Msg (T 'm_vt_nofile') | Out-Null; return }
    Set-Status (T 'm_vt_hashing')
    $script:window.Cursor = [Windows.Input.Cursors]::Wait
    try { $h = "$((Get-FileHash -LiteralPath $It.Path -Algorithm SHA256 -ErrorAction Stop).Hash)".ToLowerInvariant() }
    catch { Show-Msg $_.Exception.Message 'Error' | Out-Null; return }
    finally { $script:window.Cursor = $null }
    if ($h -notmatch '^[0-9a-f]{64}$') { return }
    Open-Unelevated ('https://www.virustotal.com/gui/file/' + $h)
    Set-Status ((T 'm_vt_opened') -f $h.Substring(0, 12))
}
# يفتح مكان العنصر في أدوات Windows / opens where the item lives in Windows' own tools
function Open-WindowsTool($It) {
    if (-not $It) { return }
    $sys = [Environment]::GetFolderPath('System')
    try {
        switch ($It.Kind) {
            'service' { Start-Process (Join-Path $sys 'mmc.exe') -ArgumentList ('"{0}"' -f (Join-Path $sys 'services.msc')) }
            'task'    { Start-Process (Join-Path $sys 'mmc.exe') -ArgumentList ('"{0}"' -f (Join-Path $sys 'taskschd.msc')) }
            'startup' {
                $ak = "$($It.ApprovedKey)"
                if (Test-StoreKey $ak) { Start-Process (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList 'ms-settings:startupapps'; return }
                if ($ak -like '*\StartupFolder') {
                    $dir = [Environment]::GetFolderPath($(if ($ak -like 'HKCU:*') { 'Startup' } else { 'CommonStartup' }))
                    $file = Join-Path $dir ([IO.Path]::GetFileName("$($It.ValueName)"))
                    if (Test-SafeFile $file) { Start-Process (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('/select,"{0}"' -f $file) }
                    elseif ($dir) { Start-Process (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"{0}"' -f $dir) }
                    return
                }
                $run = @{
                    $script:ApprovedKeys[0] = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run'
                    $script:ApprovedKeys[2] = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
                    $script:ApprovedKeys[3] = 'HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
                }[$ak]
                if (-not $run) { return }
                # محرر السجل يفتح على آخر مفتاح استُخدم / Registry Editor opens at its last used key
                $rk = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Applets\Regedit'
                if (-not (Test-Path -LiteralPath $rk)) { New-Item -Path $rk -Force | Out-Null }
                Set-ItemProperty -LiteralPath $rk -Name 'LastKey' -Value ('Computer\' + $run)
                Start-Process (Join-Path $env:SystemRoot 'regedit.exe') -ArgumentList '-m'
            }
        }
    } catch { }
}

# الإجراء الأنسب لحالة العنصر / the action that fits the item's current state
function Get-MainAction($It) {
    if ($It.IsMine) { return 'revert', (T 'b_revert'), 0xE7A7, 'MineFg' }
    if ($It.Active) { return 'disable', (T 'b_disable'), 0xECE4, 'SuspFg' }
    if ($It.Kind -eq 'service') { return 'manual', (T 'b_manual'), 0xE77B, 'CritFg' }
    return 'enable', (T 'b_enable'), 0xE73E, 'CritFg'
}
function New-GridContextMenu {
    $w = $script:window
    $cm = New-Object Windows.Controls.ContextMenu
    $cm.Style = $w.FindResource([Windows.Controls.ContextMenu]); $cm.FontSize = Get-Px 13
    $miStyle = $w.FindResource([Windows.Controls.MenuItem]); $icoStyle = $w.FindResource('Ico')
    $tflow = if ($script:IsAr) { 'RightToLeft' } else { 'LeftToRight' }
    $add = {
        param([int]$glyph, [string]$text, [scriptblock]$action)
        $mi = New-Object Windows.Controls.MenuItem
        $mi.Style = $miStyle
        $ic = New-Object Windows.Controls.TextBlock; $ic.Style = $icoStyle; $ic.Text = [string][char]$glyph; $ic.Foreground = $script:C.Muted
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $text; $tb.FlowDirection = $tflow
        $mi.Icon = $ic; $mi.Header = $tb; $mi.Add_Click($action)
        [void]$cm.Items.Add($mi)
    }
    & $add 0xECE4 (T 'b_disable') {
        $it = $script:grid.SelectedItem; if (-not $it) { return }
        $a = Get-MainAction $it; Invoke-SelectedAction $a[0] $a[1]
    }
    $sep0 = New-Object Windows.Controls.Separator; $sep0.Style = $w.FindResource('MenuSep'); [void]$cm.Items.Add($sep0)
    $script:cmMain = $cm.Items[0]
    $cm.Add_Opened({
        $it = $script:grid.SelectedItem
        if (-not $it) { $script:grid.ContextMenu.IsOpen = $false; return }
        $a = Get-MainAction $it
        $script:cmMain.Header.Text = $a[1]; $script:cmMain.Icon.Text = [string][char]$a[2]
        $script:cmMain.Icon.Foreground = $script:C[$a[3]]
    })
    & $add 0xE774 (T 'cm_google') { Search-Google (Get-ItemSearchTerm $script:grid.SelectedItem) }
    & $add 0xEBE8 (T 'cm_vt') { Open-VirusTotal $script:grid.SelectedItem }
    & $add 0xE8E5 (T 'cm_win') { Open-WindowsTool $script:grid.SelectedItem }
    $sep = New-Object Windows.Controls.Separator; $sep.Style = $w.FindResource('MenuSep'); [void]$cm.Items.Add($sep)
    & $add 0xE8C8 (T 'cm_copy_name') { $it = $script:grid.SelectedItem; if ($it) { [Windows.Clipboard]::SetText("$($it.DisplayName)") } }
    & $add 0xE71B (T 'cm_copy_path') { $it = $script:grid.SelectedItem; if ($it -and $it.CommandLine) { [Windows.Clipboard]::SetText("$($it.CommandLine)") } }
    & $add 0xE838 (T 'cm_open') { Open-FileLocation $script:grid.SelectedItem }
    return $cm
}

function Update-BootCard { $script:Boot = Get-BootInfo; Show-BootInfo }
function Show-BootInfo {
    $b = $script:Boot; if (-not $b) { return }
    $script:bootTrend.Visibility = 'Collapsed'
    if ($b.Last) {
        $script:bootValue.Text = Format-Seconds $b.Last
        $script:bootSub.Text = (T 'boot_avg') -f (Format-Seconds $b.Avg), $b.Count
        $good = $null; $c = $b.Cmp
        if ($c.State -in 'faster', 'slower') { $good = ($c.State -eq 'faster'); $script:bootTrend.Text = (T "cmp_card_$($c.State)") -f (Format-Seconds ([Math]::Abs($c.Diff))) }
        elseif ($b.PrevAvg -gt 0) {
            $d = ($b.Last - $b.PrevAvg) / $b.PrevAvg * 100
            if ([Math]::Abs($d) -ge 3) { $good = ($d -lt 0); $script:bootTrend.Text = (T $(if ($good) { 'boot_faster' } else { 'boot_slower' })) -f [int][Math]::Round([Math]::Abs($d)) }
        }
        if ($null -ne $good) { $script:bootTrend.Foreground = if ($good) { $script:C.CritFg } else { $script:C.SuspFg }; $script:bootTrend.Visibility = 'Visible' }
    } else { $script:bootValue.Text = '—'; $script:bootSub.Text = $b.Reason }
    if ($b.Up) { $script:bootUp.Text = (T 'boot_up') -f (Format-Span $b.Up) }
    $script:btnMonCard.Visibility = if (-not $script:MonOn -and -not $b.Last) { 'Visible' } else { 'Collapsed' }
    $script:btnBoot.Visibility = if ($b.Last -or $script:MonOn) { 'Visible' } else { 'Collapsed' }
}
# شريط التعريف بالمتابعة: مرة واحدة في الصفحة الرئيسية، ودائماً في «الجديد مؤخراً» ما دامت متوقفة
# The monitoring strip: once on the main page, and always on "Recently added" while it is off
function Update-MonitorStrip {
    $script:monStrip.Visibility = if (-not $script:MonOn -and ($script:ViewMode -eq 'new' -or ($script:ViewMode -eq 'all' -and -not $script:Settings.MonAsked -and $script:IsAdmin))) { 'Visible' } else { 'Collapsed' }
    $script:btnMonNo.Visibility = if ($script:ViewMode -eq 'new') { 'Collapsed' } else { 'Visible' }
}

# هل يعمل البرنامج بحساب مسؤول غير حساب المستخدم الحالي؟ (لا تُعرض أي أسماء)
# Is the app running under a different admin account than the signed-in user? (no names are shown)
function Test-OtherUser {
    try {
        $cs = "$((Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).UserName)"
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        return [bool]($cs -and $me -and $cs -ne $me)
    } catch { return $false }
}

# يربط عناصر الواجهة بأوامرها (بعد كل بناء) / connects the controls to their actions (after every build)
function Connect-Ui {
    $w = $script:window
    foreach ($n in @('grid', 'txtSearch', 'rbAll', 'rbSvc', 'rbStartup', 'rbTask', 'chkShowWin', 'chkExpert', 'chkActiveOnly', 'btnRescan', 'btnSettings', 'btnAbout',
            'btnSelectRec', 'selRecText', 'btnClearSel', 'btnApply', 'applyIcon', 'applyText', 'applyBadge', 'applyCount', 'btnRestore', 'btnRestorePoint', 'btnReport', 'btnCsv',
            'adminBanner', 'bannerText', 'btnElevate', 'infoBanner', 'infoText', 'details', 'detailsHint', 'tabAll', 'tabMine', 'tabNew', 'cntAll', 'cntMine', 'cntNew', 'badgeNew',
            'emptyState', 'emptyIcon', 'emptyTitle', 'emptyText', 'dCatPill', 'dCatDot', 'dCatText', 'mineBadge', 'mineText', 'newBadge', 'newText', 'descText',
            'btnRevert', 'btnDisable', 'btnEnable', 'btnAuto', 'btnManual', 'btnStop', 'btnStart', 'btnOpen', 'btnWeb', 'btnVT', 'btnWin', 'btnCloseDetails', 'colSide', 'sepGoogle', 'dPub', 'dInfo', 'dName', 'dReason', 'dImpact', 'btnBoot', 'btnMonCard', 'monStrip', 'btnMonOn', 'btnMonNo',
            'statusText', 'verText', 'modeText', 'modeIcon', 'lblCount', 'btnGoogle', 'btnZoomIn', 'btnZoomOut', 'zoomText', 'pageTitle', 'pageSub',
            'bootValue', 'bootSub', 'bootTrend', 'bootUp', 'scanOverlay', 'scanText', 'scanProgress', 'btnFilters', 'popFilters', 'filtersDot')) {
        Set-Variable -Name $n -Value $script:window.FindName($n) -Scope Script
    }
    $script:ColState = ''
    # الوضع والشعارات / mode & banners
    if ($script:Demo) {
        $script:modeText.Text = T 'mode_demo'; $script:modeIcon.Text = [string][char]0xE7B3; $script:modeIcon.Foreground = $script:C.New
        $script:infoText.Text = T 'demo_banner'; $script:infoBanner.Visibility = 'Visible'
    } else {
        if ($script:IsAdmin) { $script:modeText.Text = T 'mode_admin' }
        else {
            $script:modeText.Text = T 'mode_limited'; $script:modeIcon.Text = [string][char]0xE72E; $script:modeIcon.Foreground = $script:C.WarnFg
            $script:adminBanner.Visibility = 'Visible'
        }
        if ($script:IsAdmin -and $null -eq $script:OtherUser) { $script:OtherUser = Test-OtherUser }
        if ($script:OtherUser) { $script:infoText.Text = T 'banner_user'; $script:infoBanner.Visibility = 'Visible' }
    }
    $script:verText.Text = 'v{0}  ·  {1}' -f $script:Version, $script:Author
    $script:chkShowWin.IsChecked = [bool]$script:Settings.ShowWin
    switch ($script:ViewMode) { 'mine' { $script:tabMine.IsChecked = $true } 'new' { $script:tabNew.IsChecked = $true } }
    $script:zoomText.Text = '{0}%' -f [int][Math]::Round($script:Settings.Scale * 100)
    $script:btnZoomIn.Add_Click({ Set-UiScale ($script:Settings.Scale + 0.1) -Save })
    $script:btnZoomOut.Add_Click({ Set-UiScale ($script:Settings.Scale - 0.1) -Save })

    # البحث / search
    $script:btnGoogle.Add_Click({
        $q = "$($script:txtSearch.Text)".Trim()
        if (-not $q) { $q = Get-ItemSearchTerm $script:grid.SelectedItem }
        Search-Google $q
    })
    $script:txtSearch.Add_KeyDown({ param($s, $e)
        if ($e.Key -eq 'Return') { Search-Google $script:txtSearch.Text; $e.Handled = $true }
        elseif ($e.Key -eq 'Escape') { $script:txtSearch.Clear() }
    })
    $script:txtSearch.Add_TextChanged({ Update-View })

    # الجدول / grid
    $script:grid.ContextMenu = New-GridContextMenu
    $script:grid.Add_PreviewMouseRightButtonDown({ param($s, $e)
        $d = $e.OriginalSource
        while ($d -and -not ($d -is [Windows.Controls.DataGridRow])) {
            $d = if ($d -is [Windows.Media.Visual] -or $d -is [Windows.Media.Media3D.Visual3D]) { [Windows.Media.VisualTreeHelper]::GetParent($d) } else { $null }
        }
        if ($d) { $script:grid.SelectedItem = $d.Item }
    })
    $script:grid.Add_PreviewKeyDown({ param($s, $e)
        if ($e.Key -eq 'Escape' -and $script:grid.SelectedItem) { $script:grid.SelectedItem = $null; $e.Handled = $true; return }
        # المسافة تحدد/تلغي تحديد العنصر / Space ticks or unticks the selected row
        if ($e.Key -eq 'Space' -and $script:grid.SelectedItem -and -not ($e.OriginalSource -is [Windows.Controls.CheckBox])) {
            $script:grid.SelectedItem.Selected = -not $script:grid.SelectedItem.Selected; Update-Selection; $e.Handled = $true
        }
    })
    $script:grid.Add_SelectionChanged({ Update-Details })
    # أول نقرة على «التأثير» تعرض الأثقل أولاً / the first click on "Impact" shows the heaviest first
    $script:grid.Add_Sorting({ param($s, $e) if ($e.Column.SortMemberPath -eq 'ImpactSort' -and $null -eq $e.Column.SortDirection) { $e.Handled = $true; Set-ImpactSort } })
    $script:grid.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] { param($s, $e) if ($e.OriginalSource -is [Windows.Controls.CheckBox]) { Update-Selection } })

    # التنقل والفلاتر / navigation & filters
    $script:tabAll.Add_Checked({ if ($script:View) { Set-ViewMode 'all' } })
    $script:tabMine.Add_Checked({ if ($script:View) { Set-ViewMode 'mine' } })
    $script:tabNew.Add_Checked({ if ($script:View) { Set-ViewMode 'new' } })
    foreach ($rb in @($script:rbAll, $script:rbSvc, $script:rbStartup, $script:rbTask)) { $rb.Add_Checked({ Update-View }) }
    $script:chkShowWin.Add_Click({ Update-View })
    $script:chkActiveOnly.Add_Click({ Update-View })
    $script:chkExpert.Add_Click({
        if ($script:chkExpert.IsChecked) {
            $script:popFilters.IsOpen = $false
            if ("$(Show-Msg (T 'm_expert') 'Warning' 'YesNo')" -ne 'Yes') { $script:chkExpert.IsChecked = $false }
        }
        Update-View
    })
    # قائمة «تصفية» المنسدلة / the Filters drop-down
    $script:PopClosedAt = [datetime]::MinValue
    $script:popFilters.Add_Closed({ $script:PopClosedAt = Get-Date })
    $script:btnFilters.Add_Click({
        # النقر على الزر وهي مفتوحة يغلقها فقط / clicking the button while it is open just closes it
        if (((Get-Date) - $script:PopClosedAt).TotalMilliseconds -gt 300) { $script:popFilters.IsOpen = $true }
    })
    foreach ($k in $script:CardMap.Keys) {
        $btn = $w.FindName($script:CardMap[$k][0]); $btn.Tag = $k
        $btn.Add_Click({ param($s, $e)
            $script:CatFilter = if ($script:CatFilter -eq $s.Tag) { '' } else { [string]$s.Tag }
            Update-View
        })
    }

    # الأزرار / buttons
    $script:btnRescan.Add_Click({ Start-Rescan })
    $script:btnSettings.Add_Click({ Show-SettingsDialog })
    $script:btnBoot.Add_Click({ Show-BootDialog })
    $script:btnMonOn.Add_Click({ [void](Set-Monitor $true) })
    $script:btnMonCard.Add_Click({ [void](Set-Monitor $true) })
    $script:btnMonNo.Add_Click({ $script:Settings.MonAsked = $true; Save-Settings; Update-MonitorStrip; Set-Status (T 'mon_later_s') })
    $script:btnAbout.Add_Click({ Show-AboutDialog })
    $script:btnSelectRec.Add_Click({
        $n = 0
        foreach ($it in $script:View) {   # العناصر الظاهرة فقط / visible items only
            $pick = if ($script:ViewMode -eq 'mine') { $it.IsMine } else { $it.CatKey -in @('disable', 'suspicious') -and $it.Active }
            if ($pick) { $it.Selected = $true; $n++ }
        }
        Update-Selection
        Set-Status ((T 'm_selected') -f $n)
    })
    $script:btnClearSel.Add_Click({ foreach ($it in $script:Items) { $it.Selected = $false }; Update-Selection })
    $script:btnApply.Add_Click({ Invoke-BulkApply })
    $script:btnRestore.Add_Click({ Restore-AllChanges })
    $script:btnRestorePoint.Add_Click({ New-RestorePoint })
    $script:btnReport.Add_Click({ try { Export-Report } catch { Show-Msg $_.Exception.Message 'Error' | Out-Null } })
    $script:btnCsv.Add_Click({ try { Export-CsvReport } catch { Show-Msg $_.Exception.Message 'Error' | Out-Null } })
    $script:btnElevate.Add_Click({
        try {
            if ($script:Mutex) { $script:Mutex.Dispose(); $script:Mutex = $null }
            Start-Process -FilePath $script:PsExe -Verb RunAs -ErrorAction Stop -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"{0}"' -f $script:SelfPath))
            $script:window.Close()
        } catch { $n = $false; try { $script:Mutex = New-Object Threading.Mutex($true, 'Local\oPrelance.BootLens', [ref]$n) } catch { } }
    })
    $script:btnRevert.Add_Click({ Invoke-SelectedAction 'revert' (T 'b_revert') })
    $script:btnDisable.Add_Click({ Invoke-SelectedAction 'disable' (T 'b_disable') })
    $script:btnEnable.Add_Click({ Invoke-SelectedAction 'enable' (T 'b_enable') })
    $script:btnManual.Add_Click({ Invoke-SelectedAction 'manual' (T 'b_manual') })
    $script:btnAuto.Add_Click({ Invoke-SelectedAction 'auto' (T 'b_auto') })
    $script:btnStop.Add_Click({ Invoke-SelectedAction 'stop' (T 'b_stop') })
    $script:btnStart.Add_Click({ Invoke-SelectedAction 'start' (T 'b_start') })
    $script:btnOpen.Add_Click({ Open-FileLocation $script:grid.SelectedItem })
    $script:btnWeb.Add_Click({ Search-Google (Get-ItemSearchTerm $script:grid.SelectedItem) })
    $script:btnVT.Add_Click({ Open-VirusTotal $script:grid.SelectedItem })
    $script:btnWin.Add_Click({ Open-WindowsTool $script:grid.SelectedItem })
    $script:btnCloseDetails.Add_Click({ $script:grid.SelectedItem = $null })
}

function Show-MainWindow {
    $script:BuiltScale = [double]$script:Settings.Scale
    $script:window = New-XamlWindow $script:Xaml
    $script:window.Width = 1440; $script:window.Height = 920; $script:window.MinWidth = 980; $script:window.MinHeight = 600   # النافذة نفسها لا تكبر مع الخط / the window itself does not grow with the text
    $script:ZoomTimer = $null
    Connect-Ui
    $w = $script:window
    $script:Scanned = $false
    if (-not $script:KeepItems) { $script:View = $null; $script:CatFilter = '' }

    # الحجم والمكان / size & position (kept when the window is rebuilt after a theme change)
    $wa = [Windows.SystemParameters]::WorkArea
    if ($script:Placement) {
        $p = $script:Placement
        $w.WindowStartupLocation = 'Manual'; $w.Left = $p.Left; $w.Top = $p.Top; $w.Width = $p.Width; $w.Height = $p.Height
        if ($p.Max) { $w.WindowState = 'Maximized' }
    } elseif (-not $Snapshot) {
        $w.Width = [Math]::Min($w.Width, [Math]::Max($w.MinWidth, $wa.Width * 0.94))
        $w.Height = [Math]::Min($w.Height, [Math]::Max($w.MinHeight, $wa.Height * 0.94))
        # الشاشات الصغيرة: ابدأ بملء الشاشة / small screens start maximized
        if ($wa.Width -lt 1500 -or $wa.Height -lt 900) { $w.WindowState = 'Maximized' }
    }
    $w.Add_SizeChanged({ Update-Density })
    $w.Add_Closing({
        $rb = $script:window.RestoreBounds
        if (-not $rb.IsEmpty) { $script:Placement = @{ Left = $rb.Left; Top = $rb.Top; Width = $rb.Width; Height = $rb.Height; Max = ($script:window.WindowState -eq 'Maximized') } }
    })

    # تكبير الخط واختصارات / text size & shortcuts
    $w.Add_PreviewKeyDown({ param($s, $e)
        if ($e.Key -eq 'F5') { Start-Rescan; $e.Handled = $true; return }
        if (([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control) -eq 0) { return }
        switch ("$($e.Key)") {
            { $_ -in 'OemPlus', 'Add' }       { Set-UiScale ($script:Settings.Scale + 0.1) -Save; $e.Handled = $true }
            { $_ -in 'OemMinus', 'Subtract' } { Set-UiScale ($script:Settings.Scale - 0.1) -Save; $e.Handled = $true }
            { $_ -in 'D0', 'NumPad0' }        { Set-UiScale 1.0 -Save; $e.Handled = $true }
            'F' { $script:txtSearch.Focus() | Out-Null; $script:txtSearch.SelectAll(); $e.Handled = $true }
        }
    })
    $w.Add_PreviewMouseWheel({ param($s, $e)
        if (([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control) -ne 0) {
            $d = if ($e.Delta -gt 0) { 0.1 } else { -0.1 }
            Set-UiScale ($script:Settings.Scale + $d) -Save; $e.Handled = $true
        }
    })

    $w.Add_ContentRendered({
        if ($script:Scanned) { return }
        $script:Scanned = $true
        if (-not $script:MonChecked) {
            $script:MonChecked = $true
            if ($script:Demo) { $script:MonOn = $true } else { $script:MonOn = Test-Monitor }
            if ($script:MonOn -and -not $script:Demo -and -not $Snapshot) { try { [void](Write-MonitorFiles) } catch { } }   # يحدّث المسار إذا نقلت البرنامج / keeps the path right if you moved the app
        }
        if ($script:KeepItems -and $script:Items) { Bind-Items; Set-Status (T 'ready') } else { Start-Rescan }
        $script:KeepItems = $false
        Update-BootCard
        if ($Snapshot) {
            if ($env:BL_TEST_SEARCH) { $script:txtSearch.Text = $env:BL_TEST_SEARCH }
            $pick = $null
            foreach ($x in $script:View) {
                if (-not $pick) { $pick = $x }
                if ($env:BL_TEST_SELECT -and ($x.Name -eq $env:BL_TEST_SELECT -or $x.DisplayName -eq $env:BL_TEST_SELECT)) { $pick = $x; break }
            }
            if ($pick) { $script:grid.SelectedItem = $pick; $script:grid.ScrollIntoView($pick) }
            if ($env:BL_TEST_POPUP) { $script:popFilters.IsOpen = $true; Save-Snapshot $script:popFilters.Child $env:BL_TEST_POPUP; $script:popFilters.IsOpen = $false }
            switch ($Dialog) {
                'settings' { Show-SettingsDialog }
                'about'    { Show-AboutDialog }
                'boot'     { Show-BootDialog }
                default    { Save-Snapshot $script:window $Snapshot }
            }
            $script:window.Close()
        } elseif ($Dialog -and -not $script:DialogShown) {
            $script:DialogShown = $true
            switch ($Dialog) { 'settings' { Show-SettingsDialog } 'boot' { Show-BootDialog } default { Show-AboutDialog } }
        }
    })
    [void]$w.ShowDialog()
}

# ---------------- تشغيل / Run ----------------
[BlNative]::SetAppId('oPrelance.BootLens')
# نسخة واحدة فقط، حتى لا تكتب نسختان في سجل التراجع معاً / one copy at a time, so two windows never write the undo log together
if (-not $script:Demo -and -not $Snapshot) {
    Initialize-Language
    $first = $false
    try { $script:Mutex = New-Object Threading.Mutex($true, 'Local\oPrelance.BootLens', [ref]$first) } catch { $first = $false }
    if (-not $first) {
        if (-not ([BlNative]::Activate($script:StrEn.win_title))) {
            [Windows.MessageBox]::Show((T 'm_running'), 'BootLens', 'OK', 'Information') | Out-Null
        }
        exit
    }
}
$script:ViewMode = if ($Tab) { $Tab } else { 'all' }
$script:KeepItems = $false
try {
    do {
        $script:RestartUI = $false
        Initialize-Language
        Initialize-Theme
        Show-MainWindow
    } while ($script:RestartUI)
} catch {
    [Windows.MessageBox]::Show(((T 'm_start_error') -f $_.Exception.Message, $_.InvocationInfo.PositionMessage), 'BootLens', 'OK', 'Error') | Out-Null
}
