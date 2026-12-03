@echo off
rem Word to PDF converter: drag Word files (or the site's ZIP) onto this file, or double-click it to choose files.
rem The PDF is made by the Word installed on this computer, so it looks exactly like in Word.
rem The second part of this file (after "exit /b") is a PowerShell script that this file runs.
setlocal EnableDelayedExpansion
set "CONVERTER_SELF=%~f0"
set "CONVERTER_CMDLINE=!CMDCMDLINE!"
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$t=[IO.File]::ReadAllText($env:CONVERTER_SELF,[Text.Encoding]::UTF8); iex $t.Substring($t.IndexOf([char]10+'#'+'POWERSHELL'))"
exit /b

#POWERSHELL
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.Windows.Forms.Application]::EnableVisualStyles()

$Title = 'ממיר ל-PDF'

# הודעה בעברית (מימין לשמאל), מעל כל החלונות
function Show-Message([string]$text, [string]$icon = 'Information') {
    $owner = New-Object System.Windows.Forms.Form
    $owner.TopMost = $true
    [void][System.Windows.Forms.MessageBox]::Show($owner, $text, $Title,
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]$icon,
        [System.Windows.Forms.MessageBoxDefaultButton]::Button1,
        [System.Windows.Forms.MessageBoxOptions]'RightAlign, RtlReading')
    $owner.Dispose()
}

# הקובץ הורד מהאינטרנט: מסירים את הסימון, כדי ש-Windows לא ישאל כל פעם מחדש
try { Unblock-File -LiteralPath $env:CONVERTER_SELF -ErrorAction Stop } catch { }

# הקבצים שנגררו על האייקון (מתוך שורת הפקודה שבה Windows הפעיל את הקובץ)
$files = @()
foreach ($m in [regex]::Matches([string]$env:CONVERTER_CMDLINE, '"([^"]+)"|([^\s"]+)')) {
    $path = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
    if ($path -match '\.(docx|doc|zip)$' -and (Test-Path -LiteralPath $path -PathType Leaf)) {
        $files += (Get-Item -LiteralPath $path).FullName
    }
}

# לחיצה כפולה (בלי קבצים): חלון לבחירת קבצים, מתחיל בתיקיית ההורדות
if ($files.Count -eq 0) {
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = 'בחירת טפסים להמרה ל-PDF'
    $dialog.Filter = 'קובצי Word או ZIP|*.docx;*.doc;*.zip'
    $dialog.Multiselect = $true
    $downloads = Join-Path $env:USERPROFILE 'Downloads'
    if (Test-Path -LiteralPath $downloads) { $dialog.InitialDirectory = $downloads }
    if ($dialog.ShowDialog() -ne 'OK') { exit }
    $files = @($dialog.FileNames)
}

# רשימת ההמרות: כל קובץ Word -> PDF באותה תיקייה. קובץ ZIP -> תיקייה בשם שלו, עם ה-PDF-ים
$jobs = @()
$openFolders = @()
$tempFolders = @()
foreach ($file in $files) {
    if ($file -match '\.zip$') {
        $temp = Join-Path ([IO.Path]::GetTempPath()) ('pdf-converter-' + [guid]::NewGuid())
        $tempFolders += $temp
        try {
            [IO.Compression.ZipFile]::ExtractToDirectory($file, $temp)
        } catch {
            Show-Message "לא הצלחנו לפתוח את קובץ ה-ZIP:`n$file" 'Error'
            continue
        }
        $base = Join-Path (Split-Path -LiteralPath $file) ([IO.Path]::GetFileNameWithoutExtension($file))
        $target = $base
        $n = 2
        while (Test-Path -LiteralPath $target) { $target = "$base ($n)"; $n++ }
        [void](New-Item -ItemType Directory -Path $target)
        $openFolders += $target
        Get-ChildItem -LiteralPath $temp -Recurse -File | Where-Object { $_.Name -match '\.(docx|doc)$' } | ForEach-Object {
            $jobs += @{ Source = $_.FullName; Pdf = Join-Path $target ([IO.Path]::ChangeExtension($_.Name, '.pdf')) }
        }
    } else {
        $jobs += @{ Source = $file; Pdf = [IO.Path]::ChangeExtension($file, '.pdf') }
        $openFolders += (Split-Path -LiteralPath $file)
    }
}
if ($jobs.Count -eq 0) {
    Show-Message 'לא נמצאו קובצי Word להמרה.' 'Warning'
    exit
}

# ההמרה עצמה רצה ברקע (כדי שהחלון יגיב, ושאפשר יהיה לעצור אותה). היא מדווחת על ההתקדמות דרך $state.
$state = [hashtable]::Synchronized(@{
    Index = 0; Total = $jobs.Count; Beat = [DateTime]::Now; Cancel = $false; Finished = $false
    WordPid = 0; NoWord = $false; Done = 0; Failed = @()
    WordStart = 0; SlowOpen = 0; SlowOpenName = ''; SlowSave = 0; SlowSaveName = ''
})

$worker = {
    param($jobs, $state)
    try {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $step = New-Object Diagnostics.Stopwatch
    $before = @([Diagnostics.Process]::GetProcessesByName('WINWORD') | ForEach-Object { $_.Id })
    $word = $null
    try {
        $word = New-Object -ComObject Word.Application
    } catch {
        $state.NoWord = $true
        return
    }
    $state.WordStart = $clock.Elapsed.TotalSeconds
    # ה-Word שלנו בעדיפות נמוכה, כדי שהמחשב ימשיך לעבוד רגיל בזמן ההמרה
    $mine = [Diagnostics.Process]::GetProcessesByName('WINWORD') | Where-Object { $before -notcontains $_.Id } | Select-Object -First 1
    if ($mine) {
        $state.WordPid = $mine.Id
        try { $mine.PriorityClass = 'BelowNormal' } catch { }
    }
    $options = $null
    try {
        $word.Visible = $false
        $word.DisplayAlerts = 0
        $word.ScreenUpdating = $false
        try { $word.AutomationSecurity = 3 } catch { } # בלי מאקרו ובלי שאלות עליהן
        # בדיקת איות ודקדוק תוך כדי מאטה פתיחה של מסמכים בעברית. מכבים בזמן ההמרה ומחזירים בסוף כמו שהיה
        $options = $word.Options
        $spelling = $options.CheckSpellingAsYouType
        $grammar = $options.CheckGrammarAsYouType
        $options.CheckSpellingAsYouType = $false
        $options.CheckGrammarAsYouType = $false
        foreach ($job in $jobs) {
            if ($state.Cancel) { break }
            $state.Index++
            $state.Beat = [DateTime]::Now
            $doc = $null
            $name = [IO.Path]::GetFileNameWithoutExtension($job.Source)
            try {
                $step.Restart()
                # Open(קובץ, בלי שאלות המרה, לקריאה בלבד, בלי רשימת קבצים אחרונים)
                $doc = $word.Documents.Open($job.Source, $false, $true, $false)
                if ($step.Elapsed.TotalSeconds -gt $state.SlowOpen) { $state.SlowOpen = $step.Elapsed.TotalSeconds; $state.SlowOpenName = $name }
                $state.Beat = [DateTime]::Now
                $step.Restart()
                try {
                    # PDF רגיל להדפסה, בלי תגיות נגישות ובלי סימניות (הן מאטות את השמירה)
                    # (קובץ, PDF, לא לפתוח, להדפסה, כל המסמך, 1, 1, תוכן, מאפיינים, הרשאות, בלי סימניות, בלי תגיות, גופנים חסרים כתמונה, לא PDF/A)
                    $doc.ExportAsFixedFormat($job.Pdf, 17, $false, 0, 0, 1, 1, 0, $true, $true, 0, $false, $true, $false)
                } catch {
                    $doc.ExportAsFixedFormat($job.Pdf, 17)
                }
                if ($step.Elapsed.TotalSeconds -gt $state.SlowSave) { $state.SlowSave = $step.Elapsed.TotalSeconds; $state.SlowSaveName = $name }
                $state.Done++
            } catch {
                $state.Failed += [IO.Path]::GetFileName($job.Source)
            } finally {
                if ($doc) { try { $doc.Close(0) } catch { } }
            }
        }
    } finally {
        if ($options) {
            try {
                $options.CheckSpellingAsYouType = $spelling
                $options.CheckGrammarAsYouType = $grammar
            } catch { }
        }
        try { $word.Quit() } catch { }
        try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($word) } catch { }
    }
    } finally {
        $state.Finished = $true
    }
}

# חלון קטן שמראה את ההתקדמות, עם כפתור עצירה. סגירת החלון עוצרת גם את Word
$form = New-Object System.Windows.Forms.Form
$form.Text = $Title
$form.RightToLeft = 'Yes'
$form.RightToLeftLayout = $true
$form.Width = 420
$form.Height = 170
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.TopMost = $true
$label = New-Object System.Windows.Forms.Label
$label.Dock = 'Fill'
$label.TextAlign = 'MiddleCenter'
$label.Font = New-Object System.Drawing.Font('Segoe UI', 12)
$label.Text = 'פותח את Word...'
$stop = New-Object System.Windows.Forms.Button
$stop.Text = 'עצירה'
$stop.Dock = 'Bottom'
$stop.Height = 36
$stop.Add_Click({ $form.Close() })
$form.Controls.Add($label)
$form.Controls.Add($stop)
$form.Add_FormClosing({ $state.Cancel = $true })
$form.Show()

# הקבצים הורדו מהאינטרנט: מסירים את הסימון, כדי ש-Word לא יפתח אותם ב"תצוגה מוגנת"
foreach ($job in $jobs) { try { Unblock-File -LiteralPath $job.Source -ErrorAction Stop } catch { } }

$clock = [Diagnostics.Stopwatch]::StartNew()
$startedAt = Get-Date
$runspace = [RunspaceFactory]::CreateRunspace()
$runspace.ApartmentState = 'STA'
$runspace.Open()
$ps = [PowerShell]::Create()
$ps.Runspace = $runspace
[void]$ps.AddScript($worker).AddArgument($jobs).AddArgument($state)
[void]$ps.BeginInvoke()

# Word שלא עונה יותר מדקה וחצי על אותו שלב (בדרך כלל: חלון שאלה מוסתר) - עוצרים אותו
$timedOut = $false
while (-not $state.Finished) {
    [System.Windows.Forms.Application]::DoEvents()
    Start-Sleep -Milliseconds 150
    if ($state.Index -gt 0) { $label.Text = "ממיר טופס $($state.Index) מתוך $($state.Total)..." }
    $stuck = ([DateTime]::Now - $state.Beat).TotalSeconds -gt 90
    if ($state.Cancel -or $stuck) {
        $timedOut = $stuck -and -not $state.Cancel
        $state.Cancel = $true
        break
    }
}

# סוגרים רק את ה-Word שהממיר פתח (לא Word שהמשתמש עובד בו)
function Stop-OurWord {
    if ($state.WordPid) {
        Stop-Process -Id $state.WordPid -Force -ErrorAction SilentlyContinue
    } else {
        # Word עוד לא סיים להיפתח: סוגרים Word שנפתח אחרי שהממיר התחיל
        Get-Process WINWORD -ErrorAction SilentlyContinue |
            Where-Object { try { $_.StartTime -ge $startedAt } catch { $false } } |
            Stop-Process -Force -ErrorAction SilentlyContinue
    }
}
if ($state.Cancel) {
    Stop-OurWord
} else {
    # Word אמור להיסגר לבד אחרי Quit. אם לא נסגר תוך 10 שניות - סוגרים אותו
    $proc = if ($state.WordPid) { Get-Process -Id $state.WordPid -ErrorAction SilentlyContinue }
    if ($proc -and -not $proc.WaitForExit(10000)) { Stop-OurWord }
}
if ($form.Visible) { $form.Close() }
foreach ($temp in $tempFolders) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }

if ($state.NoWord) {
    Show-Message 'לא מצאנו Word במחשב הזה, ולכן אי אפשר להמיר ל-PDF.' 'Error'
    [Environment]::Exit(0)
}

$done = $state.Done
if ($done -gt 0) {
    foreach ($folder in ($openFolders | Select-Object -Unique)) { Start-Process explorer.exe -ArgumentList "`"$folder`"" }
}

$total = [math]::Round($clock.Elapsed.TotalSeconds)
$times = ''
if ($total -ge 30) {
    # איטי: מראים את הזמנים, כדי שאפשר יהיה לצלם את ההודעה ולמצוא את הסיבה
    $f = { param($x) [math]::Round($x, 1) }
    $times = "`n`nזמנים (בשניות):`n" +
        "פתיחת Word: $(& $f $state.WordStart)`n" +
        "פתיחת הטופס האיטי ביותר: $(& $f $state.SlowOpen) ($($state.SlowOpenName))`n" +
        "שמירה כ-PDF האיטית ביותר: $(& $f $state.SlowSave) ($($state.SlowSaveName))"
}

if ($timedOut) {
    Show-Message ("Word הפסיק להגיב, ולכן עצרנו אותו. נוצרו $done קובצי PDF.`n`n" +
        "מה עושים: פותחים את Word פעם אחת רגיל, סוגרים כל חלון שקופץ בו (כניסה לחשבון, הפעלה וכו'), סוגרים את Word ומנסים שוב." + $times) 'Warning'
} elseif ($state.Cancel) {
    Show-Message "ההמרה נעצרה. נוצרו $done קובצי PDF." 'Information'
} elseif ($state.Failed.Count) {
    $hint = 'אם אחד מקובצי ה-PDF פתוח בתוכנה אחרת, סגרו אותו ונסו שוב.'
    Show-Message ("נוצרו $done קובצי PDF.`n`nלא הצלחנו להמיר:`n" + ($state.Failed -join "`n") + "`n`n" + $hint + $times) 'Warning'
} else {
    Show-Message ("מוכן! נוצרו $done קובצי PDF (תוך $total שניות)." + $times)
}
# יציאה מיידית: אם ההמרה ברקע עוד תקועה, היא נעצרת יחד עם התוכנה
[Environment]::Exit(0)
