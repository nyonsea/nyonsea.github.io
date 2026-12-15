<#
.SYNOPSIS
    当初の手順書（1、2）と変更後の手順書（1A、2A）の差分を出し、TeraTerm ログで実際に何が実施されたかを分類する。

.DESCRIPTION
    入力（すべて、このスクリプトと同じフォルダ。1行が1コマンドのテキスト）
      当初の手順書    既定 1.txt, 2.txt
      変更後の手順書  既定 1A.txt, 2A.txt    （当初の手順書と、先頭から順に対応する：1↔1A、2↔2A）
      純増の手順書    既定 3.txt, 4.txt, 7.txt, 8.txt  （差分の対象にはしない。ログの分類にだけ使う）
      TeraTerm ログ   既定 T.log

    出力（out.txt と out.html。どちらも【追記】）
      0 手順書の差分      当初→変更後で、変更・削除・追加された行。ログで変更前／変更後が何回実施されたかも付ける。
      2 変更後にだけある  ログで実施されたコマンドのうち、当初の手順書に無く、変更後の手順書（1A、2A）にある。
      4 どれにも無い      ログで実施されたコマンドのうち、どの手順書にも無い。最も近い手順書の行を付ける。
      5 当初にあるが未実施 当初の手順書にあるが、ログで実施されていない。
      3 純増にだけある    ログで実施されたコマンドのうち、純増の手順書（3、4、7、8）にだけある。（HTML では既定で非表示）
      1 当初のとおり      ログで実施されたコマンドのうち、当初の手順書にあるもの。（-ShowSame を付けたときだけ出力）

    ・ログからは「プロンプトの後ろに打たれたコマンド」と SQL の継続行だけを取り出す。出力の行は読み捨てる。
    ・コマンドの照合は、空白の違いを無視した完全一致。パスワードは <PW> に置き換える（パターンによる置き換えなので、出力ファイルも確認すること）。
    ・複数行に分かれた SQL は、1つの文につなげて照合する（つないだ文が手順書に無ければ、行ごとに照合する）。
    ・照合では、全角文字は半角に、曲がった引用符（“ ” ‘ ’）と長いダッシュ（– —）は ASCII にそろえる（手順書を Word で作った場合の対策。-NoNormalize で無効）。
    ・# や -- や REM で始まる行（コメント）は、手順書でもログでも無視する。
    ・画面には件数だけを表示する。ログの内容は、このスクリプトを実行した PC の外には出ない。

.PARAMETER Original
    当初の手順書（既定 1.txt, 2.txt）。
.PARAMETER Changed
    変更後の手順書（既定 1A.txt, 2A.txt）。Original と同じ数、同じ順序で指定する。
.PARAMETER Added
    純増の手順書（既定 3.txt, 4.txt, 7.txt, 8.txt）。
.PARAMETER LogPath
    TeraTerm ログ（既定 T.log）。
.PARAMETER OutputPath
    結果（既定 out.txt）。追記する。
.PARAMETER HtmlPath
    ブラウザで見る結果（既定 out.html）。追記する。
.PARAMETER ShowSame
    「1 当初のとおり」も出力する。
.PARAMETER NoHtml
    out.html を出力しない。
.PARAMETER NoNormalize
    照合のときの、全角→半角、曲がった引用符→"と'、長いダッシュ→- の変換を行わない。
.PARAMETER KeepComments
    # や -- で始まる行（コメント）、REM で始まる行も、コマンドとして扱う。既定では、手順書とログの両方で無視する。
.PARAMETER IgnoreCase
    コマンドの照合で、大文字小文字を区別しない（既定は区別する）。
.PARAMETER TermWidth
    TeraTerm の端末の桁数。折り返された長いコマンドの復元に使う。0 は考慮しない。
.PARAMETER CheckRegex
    「確認系」とみなすコマンドの正規表現。HTML の「確認系を隠す」で隠れる対象になる。
    区分0（手順書の差分）は、変更前・変更後の両方が確認系のとき、追加・削除は、その行が確認系のときに隠れる。区分5（未実施）も、そのコマンドが確認系なら隠れる。
.PARAMETER ProcedureEncoding
    手順書の文字コード（auto／utf8／sjis／utf16）。
.PARAMETER LogEncoding
    ログの文字コード（auto／utf8／sjis／utf16）。
.PARAMETER TimestampRegex
    ログ行頭のタイムスタンプの正規表現。名前付きグループ ts と rest が必要。
.PARAMETER ShellPromptRegex
    シェルのプロンプトの正規表現。名前付きグループ cmd が必要。
.PARAMETER SqlPromptRegex
    SQL のプロンプトの正規表現。名前付きグループ cmd が必要。

.EXAMPLE
    .\Check-ProcedureChanges.ps1
    .\Check-ProcedureChanges.ps1 -Original a.txt,b.txt -Changed a2.txt,b2.txt -Added c.txt -LogPath run.log
#>
[CmdletBinding()]
param(
    [string[]]$Original = @('1.txt', '2.txt'),
    [string[]]$Changed = @('1A.txt', '2A.txt'),
    [string[]]$Added = @('3.txt', '4.txt', '7.txt', '8.txt'),
    [string]$LogPath = 'T.log',
    [string]$OutputPath = 'out.txt',
    [string]$HtmlPath = 'out.html',
    [switch]$ShowSame,
    [switch]$NoHtml,
    [switch]$KeepComments,
    [switch]$NoNormalize,
    [string]$CheckRegex = '^(?:pwd|ls|ll|cd|cat|more|less|head|tail|grep|date|whoami|id|hostname|uname|df|du|history|clear|echo|ps|env|who|top|free|show|desc|describe)(?:\s|;|$)',
    [switch]$IgnoreCase,
    [ValidateRange(0, 1000)][int]$TermWidth = 0,
    [ValidateSet('auto', 'utf8', 'sjis', 'utf16')][string]$ProcedureEncoding = 'auto',
    [ValidateSet('auto', 'utf8', 'sjis', 'utf16')][string]$LogEncoding = 'auto',
    [string]$TimestampRegex = '',
    [string]$ShellPromptRegex = '',
    [string]$SqlPromptRegex = ''
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- パスの解決（フルパスでなければ、このスクリプトと同じフォルダ）
function Resolve-InFolder {
    param([string]$p)
    if ([System.IO.Path]::IsPathRooted($p)) { return $p }
    $base = $PSScriptRoot
    if ([string]::IsNullOrEmpty($base)) { $base = (Get-Location).Path }
    return (Join-Path $base $p)
}
# powershell.exe -File では、a.txt,b.txt が1つの文字列で渡される。カンマで分けて、空は除く
function Split-List {
    param([string[]]$a)
    return @($a | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
}
$Original = @(Split-List $Original | ForEach-Object { Resolve-InFolder $_ })
$Changed = @(Split-List $Changed | ForEach-Object { Resolve-InFolder $_ })
$Added = @(Split-List $Added | ForEach-Object { Resolve-InFolder $_ })
$LogPath = Resolve-InFolder $LogPath
$OutputPath = Resolve-InFolder $OutputPath
$HtmlPath = Resolve-InFolder $HtmlPath

if ($Original.Count -ne $Changed.Count) { throw "Original と Changed は、同じ数・同じ順序で指定してください（Original $($Original.Count) 件、Changed $($Changed.Count) 件）。" }
if ($Original.Count -eq 0) { throw 'Original が指定されていません。' }
$inputFiles = @($Original + $Changed + $Added + @($LogPath))
foreach ($p in $inputFiles) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "ファイルが見つかりません: $p" }
}
$fullOut = [System.IO.Path]::GetFullPath($OutputPath)
$fullHtml = [System.IO.Path]::GetFullPath($HtmlPath)
foreach ($p in $inputFiles) {
    $fp = [System.IO.Path]::GetFullPath($p)
    if ([string]::Equals($fp, $fullOut, [System.StringComparison]::OrdinalIgnoreCase)) { throw "出力先が入力ファイルと同じです: $OutputPath" }
    if ([string]::Equals($fp, $fullHtml, [System.StringComparison]::OrdinalIgnoreCase)) { throw "HTML の出力先が入力ファイルと同じです: $HtmlPath" }
}
if ([string]::Equals($fullOut, $fullHtml, [System.StringComparison]::OrdinalIgnoreCase)) { throw 'out.txt と out.html の出力先が同じです。' }
foreach ($p in @($fullOut, $fullHtml)) {
    $d = [System.IO.Path]::GetDirectoryName($p)
    if (-not (Test-Path -LiteralPath $d -PathType Container)) { throw "出力先のフォルダがありません: $d" }
}
# 同じ名前の、別のスクリプトが作った結果ファイル（out.txt、out.html）が既にあるときは、混ざらないよう、別の名前で出力する
$txtMarker = '[Check-ProcedureChanges]'
$htmlMarker = '<!--CHECK-PROC-CHANGES-->'
function Get-SafeOutPath {
    param([string]$Path, [string]$Marker)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $Path }
    $enc = New-Object System.Text.UTF8Encoding($false)
    $old = [System.IO.File]::ReadAllText($Path, $enc)
    if ($old.Length -eq 0 -or $old.Contains($Marker)) { return $Path }
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    $name = [System.IO.Path]::GetFileNameWithoutExtension($Path)
    $ext = [System.IO.Path]::GetExtension($Path)
    # 決まった名前（out_check.txt など）にして、次回以降は、そこへ追記する。それも別のものなら、日時付きの名前にする
    $new = Join-Path $dir ($name + '_check' + $ext)
    if (Test-Path -LiteralPath $new -PathType Leaf) {
        $old2 = [System.IO.File]::ReadAllText($new, $enc)
        if ($old2.Length -gt 0 -and -not $old2.Contains($Marker)) {
            $new = Join-Path $dir ($name + '_check_' + [datetime]::Now.ToString('yyyyMMdd-HHmmss') + $ext)
        }
    }
    Write-Warning ('既存の ' + [System.IO.Path]::GetFileName($Path) + ' は別のスクリプトが作ったものなので、混ざらないよう、別の名前で出力します: ' + [System.IO.Path]::GetFileName($new))
    return $new
}
if (-not $NoHtml) { $fullHtml = Get-SafeOutPath $fullHtml $htmlMarker }
$fullOut = Get-SafeOutPath $fullOut $txtMarker

# ---------------------------------------------------------------- 文字コードの判定と読み込み
function Read-TextFile {
    param([string]$Path, [string]$Kind)
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $ms = New-Object System.IO.MemoryStream
        $fs.CopyTo($ms)
        $bytes = $ms.ToArray()
    }
    finally { $fs.Dispose() }
    $sjis = $null
    try { [System.Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance) } catch { }
    try { $sjis = [System.Text.Encoding]::GetEncoding(932) } catch { $sjis = $null }
    $text = $null
    if ($Kind -eq 'utf8') {
        $text = (New-Object System.Text.UTF8Encoding($false)).GetString($bytes)
    }
    elseif ($Kind -eq 'sjis') {
        if ($null -eq $sjis) { throw 'Shift_JIS を扱えません。utf8 を指定してください。' }
        $text = $sjis.GetString($bytes)
    }
    elseif ($Kind -eq 'utf16') {
        $text = [System.Text.Encoding]::Unicode.GetString($bytes)
    }
    else {
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
            $text = (New-Object System.Text.UTF8Encoding($false)).GetString($bytes)
        }
        elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
            $text = [System.Text.Encoding]::Unicode.GetString($bytes)
        }
        elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
            $text = [System.Text.Encoding]::BigEndianUnicode.GetString($bytes)
        }
        else {
            try {
                $text = (New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes)
            }
            catch {
                if ($null -eq $sjis) { throw 'UTF-8 として読めず、Shift_JIS も扱えません。文字コードを指定してください。' }
                $text = $sjis.GetString($bytes)
            }
        }
    }
    if ($text.Length -gt 0 -and [int]$text[0] -eq 0xFEFF) { $text = $text.Substring(1) }
    return $text
}


# ---------------------------------------------------------------- 正規表現（既定値）
$tsPattern = '^\[?(?<ts>\d{4}[-/]\d{2}[-/]\d{2}[ T]\d{2}:\d{2}:\d{2}(?:[.,]\d+)?|[A-Z][a-z]{2}\s+[A-Z][a-z]{2}\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:\s+[A-Z]{2,5})?\s+\d{4}|\d{1,3}:\d{2}:\d{2}(?:\.\d+)?)\]?\s?(?<rest>.*)$'
$shPattern = '^(?:.{0,200}?\](?=[#$](?:\s|$))|[\w\.\-]+@[\w\.\-]+(?::[^\s#$]*)?|-?(?:ba)?sh-[\d\.]+)\s*[#$]\s?(?<cmd>.*)$'
$sqlPattern = '^(?:[\w\.\$]+\s+)?SQL>\s?(?<cmd>.*)$'
$contPattern = '^ {0,2}(?<n>\d{1,4}) {1,2}(?<cmd>.*)$'
if ($TimestampRegex -ne '') { $tsPattern = $TimestampRegex }
if ($ShellPromptRegex -ne '') { $shPattern = $ShellPromptRegex }
if ($SqlPromptRegex -ne '') { $sqlPattern = $SqlPromptRegex }
$tsRe = New-Object System.Text.RegularExpressions.Regex($tsPattern)
$shRe = New-Object System.Text.RegularExpressions.Regex($shPattern)
$sqlRe = New-Object System.Text.RegularExpressions.Regex($sqlPattern)
$contRe = New-Object System.Text.RegularExpressions.Regex($contPattern)
try {
    $checkRe = New-Object System.Text.RegularExpressions.Regex($CheckRegex, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
}
catch { throw ('CheckRegex が不正です: ' + $_.Exception.Message) }

# ---------------------------------------------------------------- 制御文字を処理して、行を画面に見える形にする
$script:CtrlChars = [char[]]((0..8) + (11..31) + 127)
$script:TermWidthValue = $TermWidth

function ConvertTo-CleanLine {
    param([string]$s)
    $s = $s.TrimEnd([char]13)
    if ($s.IndexOfAny($script:CtrlChars) -lt 0) { return $s }

    # バックスペース、キャリッジリターン、主なエスケープシーケンスを処理する（簡易版）
    $buf = New-Object 'System.Collections.Generic.List[char]'
    $pos = 0
    $i = 0
    $n = $s.Length
    while ($i -lt $n) {
        $c = $s[$i]
        $code = [int]$c
        if ($code -eq 27) {
            if ($i + 1 -ge $n) { break }
            $d = $s[$i + 1]
            if ($d -ceq '[') {
                $j = $i + 2
                while ($j -lt $n -and [int]$s[$j] -ge 0x30 -and [int]$s[$j] -le 0x3F) { $j++ }
                $paramEnd = $j
                while ($j -lt $n -and [int]$s[$j] -ge 0x20 -and [int]$s[$j] -le 0x2F) { $j++ }
                if ($j -ge $n) { break }
                $final = $s[$j]
                $param = $s.Substring($i + 2, $paramEnd - ($i + 2))
                $num = -1
                $mm = [regex]::Match($param, '^\d+')
                if ($mm.Success) { $num = [int]$mm.Value }
                $cnt = $num
                if ($cnt -lt 1) { $cnt = 1 }
                if ($param.StartsWith('?') -or $param.StartsWith('>') -or $param.StartsWith('=')) {
                    # 端末モードの設定など。無視する
                }
                elseif ($final -ceq 'K') {
                    if ($num -le 0) {
                        if ($pos -lt $buf.Count) { $buf.RemoveRange($pos, $buf.Count - $pos) }
                    }
                    elseif ($num -eq 1) {
                        $upto = [math]::Min($pos + 1, $buf.Count)
                        for ($k = 0; $k -lt $upto; $k++) { $buf[$k] = [char]32 }
                    }
                    else { $buf.Clear() }
                }
                elseif ($final -ceq 'C') { $pos += $cnt }
                elseif ($final -ceq 'D') { $pos = [math]::Max(0, $pos - $cnt) }
                elseif ($final -ceq 'G') { $pos = [math]::Max(0, $cnt - 1) }
                elseif ($final -ceq 'P') {
                    if ($pos -lt $buf.Count) { $buf.RemoveRange($pos, [math]::Min($cnt, $buf.Count - $pos)) }
                }
                elseif ($final -ceq '@') {
                    while ($buf.Count -lt $pos) { $buf.Add([char]32) }
                    for ($k = 0; $k -lt $cnt; $k++) { $buf.Insert($pos, [char]32) }
                }
                elseif ($final -ceq 'X') {
                    for ($k = 0; $k -lt $cnt; $k++) {
                        if ($pos + $k -lt $buf.Count) { $buf[$pos + $k] = [char]32 }
                    }
                }
                # 色指定（m）、その他は無視する
                $i = $j + 1
                continue
            }
            elseif ($d -ceq ']') {
                $j = $i + 2
                while ($j -lt $n -and [int]$s[$j] -ne 7 -and -not ([int]$s[$j] -eq 27 -and $j + 1 -lt $n -and $s[$j + 1] -eq '\')) { $j++ }
                if ($j -lt $n -and [int]$s[$j] -eq 27) { $j++ }
                $i = $j + 1
                continue
            }
            elseif ($d -ceq '(' -or $d -ceq ')') {
                $i += 3
                continue
            }
            else {
                $i += 2
                continue
            }
        }
        elseif ($code -eq 8) {
            if ($pos -gt 0) { $pos-- }
        }
        elseif ($code -eq 13) {
            if ($script:TermWidthValue -gt 0 -and $pos -gt 0) {
                $pos = ([int][math]::Floor(($pos - 1) / $script:TermWidthValue)) * $script:TermWidthValue
            }
            else { $pos = 0 }
        }
        elseif ($code -eq 9) {
            while ($buf.Count -lt $pos) { $buf.Add([char]32) }
            if ($pos -lt $buf.Count) { $buf[$pos] = [char]32 } else { $buf.Add([char]32) }
            $pos++
        }
        elseif ($code -lt 32 -or $code -eq 127) {
            # その他の制御文字は捨てる
        }
        else {
            while ($buf.Count -lt $pos) { $buf.Add([char]32) }
            if ($pos -lt $buf.Count) { $buf[$pos] = $c } else { $buf.Add($c) }
            $pos++
        }
        $i++
    }
    return ([string]::new($buf.ToArray())).TrimEnd()
}


# ---------------------------------------------------------------- 比較用の文字列（パスワードの伏せ字化を含む）
function Get-MaskedText {
    param([string]$s)
    $t = [regex]::Replace($s, '\[[^\]]*PW[^\]]*\]', '<PW>')
    $t = [regex]::Replace($t, '(?i)(identified\s+by\s+)("[^"]*"|[^\s;]+)', '${1}<PW>')
    $t = [regex]::Replace($t, '/(?<p>[^/@\s"\x27]+)@', '/<PW>@')
    $t = [regex]::Replace($t, '(?i)\b((?:connect|conn|sqlplus|expdp|impdp)\s+(?:-\S+\s+)*[\w\.\$#]+)/("[^"]*"|[^@\s"\x27]+)', '${1}/<PW>')
    $t = [regex]::Replace($t, '(?i)\b(\w*password\w*|passwd)(\s*=\s*)("[^"]*"|[^\s;]+)', '${1}${2}<PW>')
    $t = [regex]::Replace($t, '(?i)\b(userid\s*=\s*[\w\.\$#]+)/("[^"]*"|[^@\s"\x27]+)', '${1}/<PW>')
    $t = [regex]::Replace($t, '(?i)\b((?:target|auxiliary|catalog)\s+[\w\.\$#]+)/("[^"]*"|[^@\s"\x27]+)', '${1}/<PW>')
    return ([regex]::Replace($t, '\s+', ' ')).Trim()
}

function Get-Key {
    param([string]$s)
    $t = Get-MaskedText $s
    if (-not $NoNormalize) {
        # 手順書を Word などで作ると、全角文字・曲がった引用符・長いダッシュが混ざる。照合のときだけ、半角・ASCII にそろえる（表示は元のまま）
        try { $t = $t.Normalize([System.Text.NormalizationForm]::FormKC) } catch { }
        $t = [regex]::Replace($t, '[\u201C\u201D\u201E\u201F]', '"')
        $t = [regex]::Replace($t, '[\u2018\u2019\u201A\u201B]', [string][char]39)
        $t = [regex]::Replace($t, '[\u2010\u2011\u2012\u2013\u2014\u2015\u2212]', '-')
        $t = ([regex]::Replace($t, '\s+', ' ')).Trim()
    }
    if ($IgnoreCase) { $t = $t.ToLowerInvariant() }
    return $t
}


# ---------------------------------------------------------------- タイムスタンプの解釈（解釈できなければ $null）
$script:TsFormats = [string[]]@(
    'yyyy-MM-dd HH:mm:ss.fff', 'yyyy-MM-dd HH:mm:ss.ff', 'yyyy-MM-dd HH:mm:ss.f',
    'yyyy-MM-dd HH:mm:ss.ffffff', 'yyyy-MM-dd HH:mm:ss.fffffff', 'yyyy-MM-dd HH:mm:ss'
)
function ConvertTo-LogTime {
    param([string]$s)
    if ([string]::IsNullOrEmpty($s)) { return $null }
    $t = $s.Replace(',', '.').Replace('T', ' ').Replace('/', '-')
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact($t, $script:TsFormats, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $d }
    return $null
}

# ---------------------------------------------------------------- 手順書の読み込み
$cmpr = [System.StringComparer]::Ordinal
$commentRe = New-Object System.Text.RegularExpressions.Regex('^(?:#|--|rem(?:\s|$))', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

function Get-ProcCommands {
    param([string]$Path)
    $text = Read-TextFile -Path $Path -Kind $ProcedureEncoding
    $res = New-Object 'System.Collections.Generic.List[object]'
    $no = 0
    foreach ($pl in $text.Split([char]10)) {
        $no++
        $core = ([regex]::Replace($pl.TrimEnd([char]13), '\s+', ' ')).Trim()
        $m1 = $shRe.Match($core)
        if ($m1.Success) { $core = $m1.Groups['cmd'].Value.Trim() }
        else {
            $m2 = $sqlRe.Match($core)
            if ($m2.Success) { $core = $m2.Groups['cmd'].Value.Trim() }
        }
        if ($core.Length -eq 0) { continue }
        if ($core -notmatch '[A-Za-z0-9]') { continue }
        if (-not $KeepComments -and $commentRe.IsMatch($core)) { continue }
        [void]$res.Add([pscustomobject]@{ No = $no; Key = (Get-Key $core); Display = (Get-MaskedText $core) })
    }
    return , $res
}

function Get-Label {
    param([string]$Path)
    return [System.IO.Path]::GetFileNameWithoutExtension($Path)
}

$setO = [System.Collections.Generic.HashSet[string]]::new($cmpr)
$setC = [System.Collections.Generic.HashSet[string]]::new($cmpr)
$setN = [System.Collections.Generic.HashSet[string]]::new($cmpr)
$keyWhere = [System.Collections.Generic.Dictionary[string, object]]::new($cmpr)   # キー → 載っている手順書（ラベル:行）
$origList = New-Object 'System.Collections.Generic.List[object]'                    # 未実施の判定用（当初の手順書の全行）
$allProc = New-Object 'System.Collections.Generic.List[object]'                     # 最も近い行の探索用
$pairs = New-Object 'System.Collections.Generic.List[object]'
$procCounts = New-Object 'System.Collections.Generic.List[string]'

function Register-Proc {
    param([object]$Items, [string]$Label, [object]$Set)
    foreach ($it in $Items) {
        [void]$Set.Add($it.Key)
        if (-not $keyWhere.ContainsKey($it.Key)) { $keyWhere[$it.Key] = (New-Object 'System.Collections.Generic.List[string]') }
        [void]$keyWhere[$it.Key].Add($Label + ':' + $it.No)
        [void]$allProc.Add([pscustomobject]@{ Label = $Label; No = $it.No; Key = $it.Key; Display = $it.Display })
    }
}

for ($i = 0; $i -lt $Original.Count; $i++) {
    $lo = Get-Label $Original[$i]
    $lc = Get-Label $Changed[$i]
    $io = Get-ProcCommands $Original[$i]
    $ic = Get-ProcCommands $Changed[$i]
    Register-Proc $io $lo $setO
    Register-Proc $ic $lc $setC
    foreach ($it in $io) { [void]$origList.Add([pscustomobject]@{ Label = $lo; No = $it.No; Key = $it.Key; Display = $it.Display }) }
    [void]$pairs.Add([pscustomobject]@{ LabelO = $lo; LabelC = $lc; ItemsO = $io; ItemsC = $ic })
    [void]$procCounts.Add($lo + ' ' + $io.Count + '行 / ' + $lc + ' ' + $ic.Count + '行')
}
foreach ($p in $Added) {
    $ia = Get-ProcCommands $p
    Register-Proc $ia (Get-Label $p) $setN
    [void]$procCounts.Add((Get-Label $p) + ' ' + $ia.Count + '行')
}
$lblO = (@($Original | ForEach-Object { Get-Label $_ }) -join '・')
$lblC = (@($Changed | ForEach-Object { Get-Label $_ }) -join '・')
$lblN = (@($Added | ForEach-Object { Get-Label $_ }) -join '・')
if ($lblN -eq '') { $lblN = '純増の手順書' }

# ---------------------------------------------------------------- ログから実行コマンドを取り出す
Write-Host 'ログを読み込み、解析しています（大きいログは数分かかることがあります）...'
$logText = Read-TextFile -Path $LogPath -Kind $LogEncoding
$logLines = $logText.Split([char]10)
$entries = New-Object 'System.Collections.Generic.List[object]'
$entryMap = [System.Collections.Generic.Dictionary[string, object]]::new($cmpr)
$script:execCount = 0
$hasTimestamp = 0
$sqlExpect = 0
$script:sqlBuf = $null

function Register-LogCmd {
    param([string]$Cmd, [string]$Ts, [int]$Ln)
    $c = ([regex]::Replace($Cmd, '\s+', ' ')).Trim()
    if ($c.Length -eq 0) { return }
    if (-not $KeepComments -and $commentRe.IsMatch($c)) { return }
    $script:execCount++
    $key = Get-Key $c
    if (-not $entryMap.ContainsKey($key)) {
        $timeText = $Ts
        if ($timeText -eq '') { $timeText = '時刻なし' }
        $newEn = [pscustomobject]@{ Key = $key; Display = (Get-MaskedText $c); Time = $timeText; Line = $Ln; Count = 0 }
        $entryMap[$key] = $newEn
        [void]$entries.Add($newEn)
    }
    $entryMap[$key].Count = $entryMap[$key].Count + 1
}

# 複数行に分かれた SQL：つないだ文が手順書にあれば1件として、無ければ行ごとに登録する
function Flush-SqlBuf {
    if ($null -eq $script:sqlBuf) { return }
    $buf = $script:sqlBuf
    $script:sqlBuf = $null
    if ($buf.Count -ge 2) {
        $joined = (@($buf | ForEach-Object { $_.Text }) -join ' ')
        $jk = Get-Key ([regex]::Replace($joined, '\s+', ' ').Trim())
        if ($setO.Contains($jk) -or $setC.Contains($jk) -or $setN.Contains($jk)) {
            Register-LogCmd $joined $buf[0].Ts $buf[0].Ln
            return
        }
    }
    foreach ($pc in $buf) { Register-LogCmd $pc.Text $pc.Ts $pc.Ln }
}

for ($ln = 0; $ln -lt $logLines.Length; $ln++) {
    $raw = $logLines[$ln].TrimEnd([char]13)
    if ($raw.Length -eq 0) { $sqlExpect = 0; Flush-SqlBuf; continue }
    $ts = ''
    $rest = $raw
    $mt = $tsRe.Match($raw)
    if ($mt.Success) {
        $ts = $mt.Groups['ts'].Value
        $rest = $mt.Groups['rest'].Value
        $hasTimestamp++
    }
    $text = ConvertTo-CleanLine $rest
    $m1 = $shRe.Match($text)
    if ($m1.Success) {
        $sqlExpect = 0
        Flush-SqlBuf
        Register-LogCmd $m1.Groups['cmd'].Value $ts ($ln + 1)
        continue
    }
    $m2 = $sqlRe.Match($text)
    if ($m2.Success) {
        Flush-SqlBuf
        $sqlExpect = 2
        $script:sqlBuf = New-Object 'System.Collections.Generic.List[object]'
        [void]$script:sqlBuf.Add([pscustomobject]@{ Text = $m2.Groups['cmd'].Value; Ts = $ts; Ln = ($ln + 1) })
        continue
    }
    if ($sqlExpect -gt 0) {
        $m3 = $contRe.Match($text)
        if ($m3.Success -and [int]$m3.Groups['n'].Value -eq $sqlExpect -and $null -ne $script:sqlBuf) {
            [void]$script:sqlBuf.Add([pscustomobject]@{ Text = $m3.Groups['cmd'].Value; Ts = $ts; Ln = ($ln + 1) })
            $sqlExpect++
            continue
        }
        $sqlExpect = 0
    }
    Flush-SqlBuf
}
Flush-SqlBuf
$execCount = $script:execCount

function Get-ExecCount {
    param([string]$Key)
    if ($entryMap.ContainsKey($Key)) { return [int]$entryMap[$Key].Count }
    return 0
}

# ---------------------------------------------------------------- 行単位の差分（最長共通部分列）
function Get-LineDiff {
    param([object]$A, [object]$B)
    $n = $A.Count
    $m = $B.Count
    $ops = New-Object 'System.Collections.Generic.List[object]'
    if (($n + 1) * ($m + 1) -gt 16000000) {
        $bk = [System.Collections.Generic.HashSet[string]]::new($cmpr)
        foreach ($x in $B) { [void]$bk.Add($x.Key) }
        $ak = [System.Collections.Generic.HashSet[string]]::new($cmpr)
        foreach ($x in $A) { [void]$ak.Add($x.Key) }
        for ($i = 0; $i -lt $n; $i++) { if (-not $bk.Contains($A[$i].Key)) { [void]$ops.Add([pscustomobject]@{ T = '-'; I = $i }) } }
        for ($j = 0; $j -lt $m; $j++) { if (-not $ak.Contains($B[$j].Key)) { [void]$ops.Add([pscustomobject]@{ T = '+'; I = $j }) } }
        return , $ops
    }
    $w = $m + 1
    $t = New-Object 'int[]' (($n + 1) * $w)
    for ($i = $n - 1; $i -ge 0; $i--) {
        for ($j = $m - 1; $j -ge 0; $j--) {
            if ($A[$i].Key -ceq $B[$j].Key) { $t[$i * $w + $j] = $t[($i + 1) * $w + $j + 1] + 1 }
            else {
                $d1 = $t[($i + 1) * $w + $j]
                $d2 = $t[$i * $w + $j + 1]
                if ($d1 -ge $d2) { $t[$i * $w + $j] = $d1 } else { $t[$i * $w + $j] = $d2 }
            }
        }
    }
    $i = 0
    $j = 0
    while ($i -lt $n -and $j -lt $m) {
        if ($A[$i].Key -ceq $B[$j].Key) {
            [void]$ops.Add([pscustomobject]@{ T = '='; I = $i })
            $i++
            $j++
        }
        elseif ($t[($i + 1) * $w + $j] -ge $t[$i * $w + $j + 1]) {
            [void]$ops.Add([pscustomobject]@{ T = '-'; I = $i })
            $i++
        }
        else {
            [void]$ops.Add([pscustomobject]@{ T = '+'; I = $j })
            $j++
        }
    }
    while ($i -lt $n) { [void]$ops.Add([pscustomobject]@{ T = '-'; I = $i }); $i++ }
    while ($j -lt $m) { [void]$ops.Add([pscustomobject]@{ T = '+'; I = $j }); $j++ }
    return , $ops
}

# ---------------------------------------------------------------- 出力行の組み立て
$K0 = '0 手順書の差分（' + $lblO + '→' + $lblC + '）'
$K1 = '1 ' + $lblO + 'のとおり'
$K2 = '2 ' + $lblC + 'にだけある'
$K3 = '3 ' + $lblN + 'にだけある（純増）'
$K4 = '4 どれにも無い'
$K5 = '5 ' + $lblO + 'にあるが未実施'
$kindOrder = @{ '0' = 0; '4' = 1; '2' = 2; '5' = 3; '3' = 4; '1' = 5 }
$out = New-Object 'System.Collections.Generic.List[object]'
$cnt = @{ '0c' = 0; '0d' = 0; '0a' = 0; '1' = 0; '2' = 0; '3' = 0; '4' = 0; '5' = 0 }

function Add-Row {
    param([string]$Kind, [string]$Time, [string]$Line, [string]$Count, [string]$Proc, [string]$Notes, [string]$Cmd, [string]$Corr, [bool]$IsCheck, [int]$SortNo)
    $first = $Kind.Substring(0, 1)
    [void]$out.Add([pscustomobject]@{
            Kind = $Kind; Order = [int]$kindOrder[$first]; SortNo = $SortNo
            Time = $Time; Line = $Line; Count = $Count; Proc = $Proc; Notes = $Notes; Cmd = $Cmd; Corr = $Corr; IsCheck = $IsCheck
        })
}

# 0 手順書の差分
$seq = 0
foreach ($pr in $pairs) {
    $ops = Get-LineDiff $pr.ItemsO $pr.ItemsC
    $dels = New-Object 'System.Collections.Generic.List[object]'
    $adds = New-Object 'System.Collections.Generic.List[object]'
    $flush = {
        $k = 0
        while ($k -lt [math]::Max($dels.Count, $adds.Count)) {
            $script:seq++
            $d = $null
            $a = $null
            if ($k -lt $dels.Count) { $d = $dels[$k] }
            if ($k -lt $adds.Count) { $a = $adds[$k] }
            $where = $pr.LabelO + '→' + $pr.LabelC
            if ($null -ne $d -and $null -ne $a) {
                $nb = Get-ExecCount $d.Key
                $na = Get-ExecCount $a.Key
                $note = '変更。ログで実施：変更前 ' + $nb + '回 / 変更後 ' + $na + '回'
                Add-Row $K0 '' '' '' ($where + '（' + $pr.LabelO + ' ' + $d.No + '行目 → ' + $pr.LabelC + ' ' + $a.No + '行目）') $note $d.Display $a.Display ($checkRe.IsMatch($d.Display) -and $checkRe.IsMatch($a.Display)) $script:seq
                $cnt['0c']++
            }
            elseif ($null -ne $d) {
                $nb = Get-ExecCount $d.Key
                $note = '削除。ログで実施：変更前 ' + $nb + '回'
                Add-Row $K0 '' '' '' ($where + '（' + $pr.LabelO + ' ' + $d.No + '行目）') $note $d.Display '（なし）' ($checkRe.IsMatch($d.Display)) $script:seq
                $cnt['0d']++
            }
            else {
                $na = Get-ExecCount $a.Key
                $note = '追加。ログで実施：変更後 ' + $na + '回'
                Add-Row $K0 '' '' '' ($where + '（' + $pr.LabelC + ' ' + $a.No + '行目）') $note '（なし）' $a.Display ($checkRe.IsMatch($a.Display)) $script:seq
                $cnt['0a']++
            }
            $k++
        }
        $dels.Clear()
        $adds.Clear()
    }
    foreach ($op in $ops) {
        if ($op.T -eq '=') { & $flush }
        elseif ($op.T -eq '-') { [void]$dels.Add($pr.ItemsO[$op.I]) }
        else { [void]$adds.Add($pr.ItemsC[$op.I]) }
    }
    & $flush
}

# ログの実行コマンドの分類
$tokSplit = New-Object System.Text.RegularExpressions.Regex('[\s=,;()\x27"/@:\\]+')
function Get-TokenSet {
    param([string]$s)
    $hs = [System.Collections.Generic.HashSet[string]]::new($cmpr)
    foreach ($t in $tokSplit.Split($s)) { if ($t.Length -gt 0) { [void]$hs.Add($t) } }
    return , $hs
}
$procTok = $null
$postings = $null

foreach ($en in $entries) {
    $kind = ''
    $corr = ''
    $where = ''
    if ($setO.Contains($en.Key)) {
        $kind = $K1
        $cnt['1']++
        if (-not $ShowSame) { continue }
    }
    elseif ($setC.Contains($en.Key)) { $kind = $K2; $cnt['2']++ }
    elseif ($setN.Contains($en.Key)) { $kind = $K3; $cnt['3']++ }
    else { $kind = $K4; $cnt['4']++ }
    if ($keyWhere.ContainsKey($en.Key)) { $where = (($keyWhere[$en.Key] | Select-Object -First 4) -join ', ') }
    if ($kind -eq $K4) {
        # 最も近い手順書の行（トークンの一致度）。珍しいトークンを共有する行だけを候補にして、速度を保つ
        if ($null -eq $procTok) {
            $procTok = New-Object 'System.Collections.Generic.List[object]'
            $postings = [System.Collections.Generic.Dictionary[string, object]]::new($cmpr)
            $seenK = [System.Collections.Generic.HashSet[string]]::new($cmpr)
            foreach ($pp in $allProc) {
                if (-not $seenK.Add($pp.Key)) { continue }
                $ts2 = Get-TokenSet $pp.Display
                $idx = $procTok.Count
                [void]$procTok.Add([pscustomobject]@{ Tok = $ts2; Ref = $pp })
                foreach ($x in $ts2) {
                    if (-not $postings.ContainsKey($x)) { $postings[$x] = (New-Object 'System.Collections.Generic.List[int]') }
                    [void]$postings[$x].Add($idx)
                }
            }
        }
        $lt = Get-TokenSet $en.Display
        $cand = New-Object 'System.Collections.Generic.HashSet[int]'
        $rare = ''
        $rareN = [int]::MaxValue
        foreach ($x in $lt) {
            if (-not $postings.ContainsKey($x)) { continue }
            $pl = $postings[$x]
            if ($pl.Count -lt $rareN) { $rareN = $pl.Count; $rare = $x }
            if ($pl.Count -le 30) { foreach ($ix in $pl) { [void]$cand.Add($ix) } }
        }
        if ($cand.Count -eq 0 -and $rare -ne '') {
            $pl = $postings[$rare]
            $lim = [math]::Min($pl.Count, 300)
            for ($q = 0; $q -lt $lim; $q++) { [void]$cand.Add($pl[$q]) }
        }
        $bestScore = 0.0
        $best = $null
        foreach ($ix in $cand) {
            $pt = $procTok[$ix]
            $inter = 0
            foreach ($x in $lt) { if ($pt.Tok.Contains($x)) { $inter++ } }
            $union = $lt.Count + $pt.Tok.Count - $inter
            if ($union -le 0) { continue }
            $score = $inter / $union
            if ($score -gt $bestScore) { $bestScore = $score; $best = $pt.Ref }
        }
        if ($null -ne $best -and $bestScore -ge 0.4) {
            $corr = '近い行：' + $best.Label + ' ' + $best.No + '行目：' + $best.Display
        }
    }
    Add-Row $kind $en.Time ([string]$en.Line) ([string]$en.Count) $where '' $en.Display $corr ($checkRe.IsMatch($en.Display)) ([int]$en.Line)
}

# 5 当初の手順書にあるが、ログで実施されていない
$seen5 = [System.Collections.Generic.HashSet[string]]::new($cmpr)
foreach ($it in $origList) {
    if ($entryMap.ContainsKey($it.Key)) { continue }
    if (-not $seen5.Add($it.Key)) { continue }
    $cnt['5']++
    if ($setC.Contains($it.Key)) { $note = $lblC + 'にもある（なのに未実施）' } else { $note = $lblC + 'に無い（変更で削除、または書き換え）' }
    Add-Row $K5 '' '' '0' ($it.Label + ':' + $it.No) $note $it.Display '' ($checkRe.IsMatch($it.Display)) $seq
    $seq++
}

$sorted = @($out | Sort-Object -Property @{ Expression = { $_.Order } }, @{ Expression = { $_.SortNo } })

# Excel で開いたとき、= + - @ で始まるセルが数式として解釈されないよう、先頭に空白を1つ付ける
function Protect-Cell {
    param([string]$s)
    $t = $s.Replace("`t", ' ')
    if ($t.Length -gt 0 -and '=+-@'.IndexOf($t[0]) -ge 0) { return (' ' + $t) }
    return $t
}

# ---------------------------------------------------------------- 追記（上書きはしない）
$headers = @('区分', '時刻', 'ログ行', '回数', '手順書', '備考', 'コマンド（ログ／変更前）', '対応（変更後／近い手順書の行）')
$sb = New-Object System.Text.StringBuilder
[void]$sb.Append('# 実行 ' + $txtMarker + ' ' + [datetime]::Now.ToString('yyyy-MM-dd HH:mm') + '  当初=' + $lblO + '  変更後=' + $lblC + '  純増=' + $lblN + '  ログ=' + [System.IO.Path]::GetFileName($LogPath) + "`r`n")
[void]$sb.Append(($headers -join "`t") + "`r`n")
foreach ($r in $sorted) {
    $cols = @($r.Kind, $r.Time, $r.Line, $r.Count, $r.Proc, $r.Notes, (Protect-Cell $r.Cmd), (Protect-Cell $r.Corr))
    [void]$sb.Append(($cols -join "`t") + "`r`n")
}
try {
    if (Test-Path -LiteralPath $fullOut -PathType Leaf) {
        [System.IO.File]::AppendAllText($fullOut, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    }
    else {
        [System.IO.File]::AppendAllText($fullOut, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
    }
}
catch [System.IO.IOException] {
    throw ('出力ファイルに書き込めません。Excel などで開いていないか確認してください: ' + $fullOut)
}

# ---------------------------------------------------------------- HTML（ブラウザで見る用）。追記式：マーカーの手前に、実行ごとの表を挿入する
function ConvertTo-HtmlText {
    param([string]$s)
    return $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;').Replace("'", '&#39;')
}

$htmlHead = @'
<!DOCTYPE html>
<html lang="ja">
<head>
<meta charset="utf-8">
<!--CHECK-PROC-CHANGES-->
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
<title>手順書の変更と、ログの実施内容</title>
<style>
body { font-family: "Meiryo", "Yu Gothic", sans-serif; font-size: 14px; margin: 16px; color: #222; }
h1 { font-size: 18px; margin: 0 0 8px; }
h2 { font-size: 15px; margin: 20px 0 6px; }
#bar { position: sticky; top: 0; background: #f4f4f4; border: 1px solid #ccc; padding: 8px; margin-bottom: 8px; }
#bar label { margin-right: 14px; white-space: nowrap; }
#q { width: 300px; }
table { border-collapse: collapse; width: 100%; }
th, td { border: 1px solid #bbb; padding: 3px 6px; text-align: left; vertical-align: top; }
th { background: #e8eef7; cursor: pointer; white-space: nowrap; }
td.num { text-align: right; }
td.cmd { font-family: Consolas, "MS Gothic", monospace; white-space: pre-wrap; word-break: break-all; }
tr[data-k="0"] td:first-child { background: #e3e8f5; }
tr[data-k="1"] td:first-child { background: #e6f4ea; }
tr[data-k="2"] td:first-child { background: #fff2cc; }
tr[data-k="3"] td:first-child { background: #eeeeee; }
tr[data-k="4"] td:first-child { background: #fde2e2; }
tr[data-k="5"] td:first-child { background: #fde8cf; }
.note { color: #555; font-size: 12px; }
</style>
</head>
<body>
<h1>手順書の変更と、ログの実施内容</h1>
<div id="bar">
<label><input type="checkbox" data-kind="0" checked> @@K0@@</label>
<label><input type="checkbox" data-kind="4" checked> @@K4@@</label>
<label><input type="checkbox" data-kind="2" checked> @@K2@@</label>
<label><input type="checkbox" data-kind="5" checked> @@K5@@</label>
<label><input type="checkbox" data-kind="3"> @@K3@@</label>
<label><input type="checkbox" data-kind="1" checked> @@K1@@</label>
<label><input type="checkbox" id="hidechk"> 確認系（pwd・ls など）を隠す</label>
<label>検索 <input type="text" id="q" placeholder="コマンドの一部"></label>
<span id="cnt"></span>
</div>
<div class="note">列見出しをクリックすると、並べ替えます。パスワードは &lt;PW&gt; に置き換えてあります。ログの行番号で、ログ側の出力を確認できます。</div>
<!--RUNS-START-->
'@

$htmlTail = @'
<!--RUNS-END-->
<script>
(function () {
  var q = document.getElementById('q');
  var cnt = document.getElementById('cnt');
  var hideChk = document.getElementById('hidechk');
  var boxes = document.querySelectorAll('input[data-kind]');
  function apply() {
    var on = {};
    var i;
    for (i = 0; i < boxes.length; i++) { on[boxes[i].getAttribute('data-kind')] = boxes[i].checked; }
    var t = q.value.toLowerCase();
    var rows = document.querySelectorAll('tbody tr');
    var shown = 0;
    for (i = 0; i < rows.length; i++) {
      var r = rows[i];
      var ok = on[r.getAttribute('data-k')] !== false;
      if (ok && hideChk.checked && r.getAttribute('data-chk') === '1') { ok = false; }
      if (ok && t !== '' && r.textContent.toLowerCase().indexOf(t) < 0) { ok = false; }
      r.style.display = ok ? '' : 'none';
      if (ok) { shown++; }
    }
    cnt.textContent = shown + ' / ' + rows.length + ' 行';
  }
  var k;
  for (k = 0; k < boxes.length; k++) { boxes[k].addEventListener('change', apply); }
  hideChk.addEventListener('change', apply);
  q.addEventListener('input', apply);
  var ths = document.querySelectorAll('th');
  function sortBy(th) {
    var table = th.parentNode.parentNode.parentNode;
    var idx = 0;
    var sib = th;
    while (sib.previousElementSibling) { idx++; sib = sib.previousElementSibling; }
    var numeric = th.getAttribute('data-num') === '1';
    var dir = th.getAttribute('data-dir') === 'asc' ? 'desc' : 'asc';
    var all = table.querySelectorAll('th');
    var j;
    for (j = 0; j < all.length; j++) { all[j].removeAttribute('data-dir'); }
    th.setAttribute('data-dir', dir);
    var tbody = table.tBodies[0];
    var list = Array.prototype.slice.call(tbody.rows);
    list.sort(function (a, b) {
      var x = a.cells[idx].textContent;
      var y = b.cells[idx].textContent;
      var c;
      if (numeric) { c = (parseFloat(x) || 0) - (parseFloat(y) || 0); }
      else { c = x < y ? -1 : (x > y ? 1 : 0); }
      return dir === 'asc' ? c : -c;
    });
    for (j = 0; j < list.length; j++) { tbody.appendChild(list[j]); }
  }
  for (k = 0; k < ths.length; k++) {
    (function (th) { th.addEventListener('click', function () { sortBy(th); }); })(ths[k]);
  }
  apply();
})();
</script>
</body>
</html>
'@

$htmlHead = $htmlHead.Replace('@@K0@@', (ConvertTo-HtmlText $K0)).Replace('@@K1@@', (ConvertTo-HtmlText $K1)).Replace('@@K2@@', (ConvertTo-HtmlText $K2)).Replace('@@K3@@', (ConvertTo-HtmlText $K3)).Replace('@@K4@@', (ConvertTo-HtmlText $K4)).Replace('@@K5@@', (ConvertTo-HtmlText $K5))

$htmlEnd = '<!--RUNS-END-->'
$htmlWritten = $false
if (-not $NoHtml) {
    $hs = New-Object System.Text.StringBuilder
    [void]$hs.Append('<section class="run">' + "`n")
    [void]$hs.Append('<h2>実行 ' + [datetime]::Now.ToString('yyyy-MM-dd HH:mm') + '　当初=' + (ConvertTo-HtmlText $lblO) + '　変更後=' + (ConvertTo-HtmlText $lblC) + '　純増=' + (ConvertTo-HtmlText $lblN) + '　ログ=' + (ConvertTo-HtmlText ([System.IO.Path]::GetFileName($LogPath))) + '</h2>' + "`n")
    if ($sorted.Count -eq 0) {
        [void]$hs.Append('<p>出力する行は、ありませんでした。</p>' + "`n")
    }
    else {
        [void]$hs.Append('<table><thead><tr>')
        $nums = @(0, 0, 1, 1, 0, 0, 0, 0)
        for ($hi = 0; $hi -lt $headers.Count; $hi++) {
            [void]$hs.Append('<th data-num="' + $nums[$hi] + '">' + (ConvertTo-HtmlText $headers[$hi]) + '</th>')
        }
        [void]$hs.Append('</tr></thead><tbody>' + "`n")
        foreach ($hr in $sorted) {
            $chk = '0'
            if ($hr.IsCheck) { $chk = '1' }
            [void]$hs.Append('<tr data-k="' + $hr.Kind.Substring(0, 1) + '" data-chk="' + $chk + '">')
            [void]$hs.Append('<td>' + (ConvertTo-HtmlText $hr.Kind) + '</td>')
            [void]$hs.Append('<td>' + (ConvertTo-HtmlText $hr.Time) + '</td>')
            [void]$hs.Append('<td class="num">' + (ConvertTo-HtmlText $hr.Line) + '</td>')
            [void]$hs.Append('<td class="num">' + (ConvertTo-HtmlText $hr.Count) + '</td>')
            [void]$hs.Append('<td>' + (ConvertTo-HtmlText $hr.Proc) + '</td>')
            [void]$hs.Append('<td>' + (ConvertTo-HtmlText $hr.Notes) + '</td>')
            [void]$hs.Append('<td class="cmd">' + (ConvertTo-HtmlText $hr.Cmd) + '</td>')
            [void]$hs.Append('<td class="cmd">' + (ConvertTo-HtmlText $hr.Corr) + '</td>')
            [void]$hs.Append('</tr>' + "`n")
        }
        [void]$hs.Append('</tbody></table>' + "`n")
    }
    [void]$hs.Append('</section>' + "`n")
    $enc8 = New-Object System.Text.UTF8Encoding($false)
    try {
        if (Test-Path -LiteralPath $fullHtml -PathType Leaf) {
            $old = [System.IO.File]::ReadAllText($fullHtml, $enc8)
            $at = $old.LastIndexOf($htmlEnd)
            if ($at -lt 0) {
                Write-Warning ('既存の HTML にマーカーが無いため、HTML への追記を行いませんでした（out.txt には追記済み）: ' + $fullHtml)
            }
            else {
                [System.IO.File]::WriteAllText($fullHtml, $old.Insert($at, $hs.ToString()), $enc8)
                $htmlWritten = $true
            }
        }
        else {
            [System.IO.File]::WriteAllText($fullHtml, ($htmlHead + $hs.ToString() + $htmlTail), $enc8)
            $htmlWritten = $true
        }
    }
    catch [System.IO.IOException] {
        Write-Warning ('HTML に書き込めませんでした（開いているプログラムを閉じて、再実行してください）: ' + $fullHtml)
    }
}

# ---------------------------------------------------------------- 件数だけ画面に表示（コマンドの内容は表示しない）
Write-Host ('手順書の行数（空行除く）: ' + ($procCounts -join ' ／ '))
Write-Host ('ログの実行コマンド      : ' + $execCount + ' 行（重複を除くと ' + $entries.Count + '）')
Write-Host ('タイムスタンプを認識した行: ' + $hasTimestamp + ' / ' + $logLines.Length)
Write-Host ('0 手順書の差分          : 変更 ' + $cnt['0c'] + '、削除 ' + $cnt['0d'] + '、追加 ' + $cnt['0a'])
Write-Host ('ログの実行コマンド（重複除く）の分類')
Write-Host ('  1 ' + $lblO + 'のとおり      : ' + $cnt['1'])
Write-Host ('  2 ' + $lblC + 'にだけある    : ' + $cnt['2'])
Write-Host ('  3 ' + $lblN + 'にだけある（純増）: ' + $cnt['3'])
Write-Host ('  4 どれにも無い        : ' + $cnt['4'])
Write-Host ('5 ' + $lblO + 'にあるが未実施: ' + $cnt['5'])
Write-Host ('追記先: ' + $fullOut)
if ($htmlWritten) { Write-Host ('追記先（HTML、ブラウザで開く）: ' + $fullHtml) }
if ($execCount -eq 0) {
    Write-Host 'ログからコマンドを1つも取り出せなかった。プロンプトの形式が想定と違う可能性がある（-ShellPromptRegex で指定できる）。'
}
