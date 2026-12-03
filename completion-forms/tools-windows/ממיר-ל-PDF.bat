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

# חלון קטן שמראה את ההתקדמות
$form = New-Object System.Windows.Forms.Form
$form.Text = $Title
$form.RightToLeft = 'Yes'
$form.RightToLeftLayout = $true
$form.Width = 420
$form.Height = 140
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
$form.Controls.Add($label)
$form.Show()
[System.Windows.Forms.Application]::DoEvents()

$word = $null
try {
    $word = New-Object -ComObject Word.Application
} catch {
    $form.Close()
    Show-Message 'לא מצאנו Word במחשב הזה, ולכן אי אפשר להמיר ל-PDF.' 'Error'
    exit
}

$done = 0
$failed = @()
try {
    $word.Visible = $false
    $word.DisplayAlerts = 0
    $i = 0
    foreach ($job in $jobs) {
        $i++
        $label.Text = "ממיר טופס $i מתוך $($jobs.Count)..."
        [System.Windows.Forms.Application]::DoEvents()
        $doc = $null
        try {
            try { Unblock-File -LiteralPath $job.Source -ErrorAction Stop } catch { }
            # Open(קובץ, בלי שאלות המרה, לקריאה בלבד, בלי רשימת קבצים אחרונים)
            $doc = $word.Documents.Open($job.Source, $false, $true, $false)
            $doc.ExportAsFixedFormat($job.Pdf, 17) # 17 = PDF
            $done++
        } catch {
            $failed += [IO.Path]::GetFileName($job.Source)
        } finally {
            if ($doc) { try { $doc.Close(0) } catch { } }
        }
    }
} finally {
    try { $word.Quit() } catch { }
    [void][Runtime.InteropServices.Marshal]::ReleaseComObject($word)
    foreach ($temp in $tempFolders) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
    $form.Close()
}

foreach ($folder in ($openFolders | Select-Object -Unique)) { Start-Process explorer.exe -ArgumentList "`"$folder`"" }

if ($failed.Count) {
    $hint = 'אם אחד מקובצי ה-PDF פתוח בתוכנה אחרת, סגרו אותו ונסו שוב.'
    Show-Message ("נוצרו $done קובצי PDF.`n`nלא הצלחנו להמיר:`n" + ($failed -join "`n") + "`n`n" + $hint) 'Warning'
} else {
    Show-Message "מוכן! נוצרו $done קובצי PDF."
}
