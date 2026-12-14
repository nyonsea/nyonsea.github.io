<#
.SYNOPSIS
    TeraTerm ログの実行コマンドのうち、手順書に無いものを取り出して、out.txt に追記する。

.DESCRIPTION
    ・ログから「実行されたコマンド」だけを取り出す（プロンプトの後ろに打たれたコマンド、SQL の継続行）。
      プロンプトで始まらない行（コマンドの出力）は読み捨てる。
    ・手順書の各行と照合し、手順書にあるコマンドは除く。残ったものを、次の区分で出力する。
        A 手順書に無い           手順書のどの行にも一致しない。
        B 可変部のみ相違         unique.txt の「ユニークな部分」（PDB名など）を除くと、手順書の行と一致する。
                                 例：DB01 の手順を DB02、DB03 にも実施した。
        C 回数超過               手順書にあるコマンドだが、手順書に書かれた回数より多く実施された。
    ・同じコマンドの繰り返しは1行にまとめ、回数を付ける。
    ・備考欄：確認系のコマンド（pwd、ls、cat など）、入力間隔が極端に短いコマンド（@実行による echo や貼り付けの可能性）を示す。
    ・出力はタブ区切り。out.txt に【追記】する（上書きしない）。Excel で開ける。
    ・パスワードは <PW> に置き換える。コマンドの出力は、結果に含めない（ログの行番号で、ログ側を確認できる）。
    ・画面には、件数だけを表示する。

.PARAMETER ProcedurePath
    第1引数。手順書のテキスト（既定 procedure.txt）。フルパスでなければ、このスクリプトと同じフォルダから読む。

.PARAMETER LogPath
    第2引数。TeraTerm ログ（既定 teraterm.log）。同じフォルダから読む。

.PARAMETER OutputPath
    第3引数。結果ファイル（既定 out.txt）。同じフォルダに【追記】する。

.PARAMETER UniquePath
    ユニークなパラメータの正規表現を、1行に1つ書いたファイル（既定 unique.txt）。# で始まる行はコメント。

.PARAMETER CheckRegex
    「確認系」とみなすコマンドの正規表現（大文字小文字は区別しない）。

.PARAMETER ShortGapSec
    入力間隔が短いとみなす秒数（既定 0.3）。
    TeraTerm のタイムスタンプは行の先頭が現れた時刻なので、コマンド行の時刻と次の行の時刻の差が、入力にかかった時間に近い。

.PARAMETER IgnoreCase
    コマンドの照合で、大文字小文字を区別しない（既定は区別する）。

.PARAMETER TermWidth
    TeraTerm の端末の桁数（例 80、120）。折り返された長いコマンドの復元に使う。0 は考慮しない。

.PARAMETER ProcedureEncoding
    手順書の文字コード（auto／utf8／sjis／utf16）。既定 auto。

.PARAMETER LogEncoding
    ログの文字コード（auto／utf8／sjis／utf16）。既定 auto。

.PARAMETER TimestampRegex
    ログ行頭のタイムスタンプの正規表現を、自分で指定する場合に使う。名前付きグループ ts と rest が必要。

.PARAMETER ShellPromptRegex
    シェルのプロンプトの正規表現を、自分で指定する場合に使う。名前付きグループ cmd が必要。

.PARAMETER SqlPromptRegex
    SQL のプロンプトの正規表現を、自分で指定する場合に使う。名前付きグループ cmd が必要。

.EXAMPLE
    .\Find-UnlistedCommands.ps1
    （同じフォルダの procedure.txt と teraterm.log を調べ、out.txt に追記）
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$ProcedurePath = 'procedure.txt',
    [Parameter(Position = 1)][string]$LogPath = 'teraterm.log',
    [Parameter(Position = 2)][string]$OutputPath = 'out.txt',
    [string]$UniquePath = 'unique.txt',
    [string]$CheckRegex = '^(?:pwd|ls|ll|cd|cat|more|less|head|tail|grep|date|whoami|id|hostname|uname|df|du|history|clear|echo|ps|env|who|top|free|show|desc|describe)(?:\s|;|$)',
    [double]$ShortGapSec = 0.3,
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
$ProcedurePath = Resolve-InFolder $ProcedurePath
$LogPath = Resolve-InFolder $LogPath
$OutputPath = Resolve-InFolder $OutputPath
$UniquePath = Resolve-InFolder $UniquePath

foreach ($p in @($ProcedurePath, $LogPath)) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "ファイルが見つかりません: $p" }
}
$fullOut = [System.IO.Path]::GetFullPath($OutputPath)
foreach ($p in @($ProcedurePath, $LogPath)) {
    if ([string]::Equals([System.IO.Path]::GetFullPath($p), $fullOut, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "出力先が入力ファイルと同じです: $OutputPath"
    }
}
$outDir = [System.IO.Path]::GetDirectoryName($fullOut)
if (-not (Test-Path -LiteralPath $outDir -PathType Container)) { throw "出力先のフォルダがありません: $outDir" }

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
$shPattern = '^(?:\[[^\]]*@[^\]]*\]|[\w\.\-]+@[\w\.\-]+(?::[^\s#$]*)?|-?(?:ba)?sh-[\d\.]+)\s*[#$]\s?(?<cmd>.*)$'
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
    return ([regex]::Replace($t, '\s+', ' ')).Trim()
}

function Get-Key {
    param([string]$s)
    $t = Get-MaskedText $s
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

# ---------------------------------------------------------------- ユニーク（可変）なパラメータの定義
$uniquePatterns = New-Object 'System.Collections.Generic.List[string]'
if (Test-Path -LiteralPath $UniquePath -PathType Leaf) {
    $uText = Read-TextFile -Path $UniquePath -Kind 'auto'
    foreach ($u in $uText.Split([char]10)) {
        $u = $u.TrimEnd([char]13)
        if ($u.Trim().Length -eq 0) { continue }
        if ($u.TrimStart().StartsWith('#')) { continue }
        [void]$uniquePatterns.Add($u)
    }
    $uniqueSource = $UniquePath
}
else {
    [void]$uniquePatterns.Add('\[[^\]]*\]')
    [void]$uniquePatterns.Add('PDB_TMT[A-Za-z]*TEST\d+')
    [void]$uniquePatterns.Add('TMT[A-Za-z]*TEST\d+(?:_\d+)?')
    [void]$uniquePatterns.Add('PDBTEST\d+')
    $uniqueSource = '（スクリプト内の既定値）'
}
$uniqRe = $null
if ($uniquePatterns.Count -gt 0) {
    $parts = New-Object 'System.Collections.Generic.List[string]'
    foreach ($u in $uniquePatterns) { [void]$parts.Add('(?:' + $u + ')') }
    try {
        $uniqRe = New-Object System.Text.RegularExpressions.Regex(($parts -join '|'), [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    catch {
        throw ('ユニークなパラメータの正規表現が不正です（' + $uniqueSource + '）: ' + $_.Exception.Message)
    }
}

# 手順書の1行（除く前の「核」）を、検索用の正規表現に変える。ユニークな部分は \S*（空白以外の任意の文字列）にする
function ConvertTo-LiteralPattern {
    param([string]$seg)
    $e = [regex]::Escape($seg)
    return $e.Replace('\ ', '\s+')
}

function ConvertTo-SearchPattern {
    param([string]$core)
    $sb = New-Object System.Text.StringBuilder
    $literal = New-Object System.Text.StringBuilder
    $pos = 0
    if ($null -ne $uniqRe) {
        foreach ($mm in $uniqRe.Matches($core)) {
            if ($mm.Length -eq 0) { continue }
            if ($mm.Index -lt $pos) { continue }
            $seg = $core.Substring($pos, $mm.Index - $pos)
            [void]$literal.Append($seg)
            [void]$sb.Append((ConvertTo-LiteralPattern $seg))
            [void]$sb.Append('\S*')
            $pos = $mm.Index + $mm.Length
        }
    }
    $seg = $core.Substring($pos)
    [void]$literal.Append($seg)
    [void]$sb.Append((ConvertTo-LiteralPattern $seg))
    # ユニークな部分を除いたあとに、英数字が1文字も残らない行は、検索の対象外にする
    if ($literal.ToString() -notmatch '[A-Za-z0-9]') { return $null }
    return ('^' + $sb.ToString() + '$')
}


# ---------------------------------------------------------------- 手順書の読み込み
$reOpt = [System.Text.RegularExpressions.RegexOptions]::None
if ($IgnoreCase) { $reOpt = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase }
$procText = Read-TextFile -Path $ProcedurePath -Kind $ProcedureEncoding
$procLines = $procText.Split([char]10)
$pCount = New-Object 'System.Collections.Generic.Dictionary[string,int]'
$pPatterns = New-Object 'System.Collections.Generic.List[object]'
$patSeen = New-Object 'System.Collections.Generic.HashSet[string]'
$procLineCount = 0
foreach ($pl in $procLines) {
    $core = ([regex]::Replace($pl.TrimEnd([char]13), '\s+', ' ')).Trim()
    $m1 = $shRe.Match($core)
    if ($m1.Success) { $core = $m1.Groups['cmd'].Value.Trim() }
    else {
        $m2 = $sqlRe.Match($core)
        if ($m2.Success) { $core = $m2.Groups['cmd'].Value.Trim() }
    }
    if ($core.Length -eq 0) { continue }
    if ($core -notmatch '[A-Za-z0-9]') { continue }
    $procLineCount++
    $key = Get-Key $core
    if ($pCount.ContainsKey($key)) { $pCount[$key] = $pCount[$key] + 1 }
    else { $pCount[$key] = 1 }
    $pat = ConvertTo-SearchPattern $core
    if ($null -ne $pat -and $null -ne $uniqRe) {
        $um = $uniqRe.Match($core)
        if ($um.Success -and $um.Index -eq 0 -and $um.Length -gt 0) { $pat = $null }
    }
    if ($null -ne $pat -and $patSeen.Add($pat)) {
        [void]$pPatterns.Add([pscustomobject]@{
                Re   = (New-Object System.Text.RegularExpressions.Regex($pat, $reOpt))
                Text = (Get-MaskedText $core)
            })
    }
}

# ---------------------------------------------------------------- ログから実行コマンドを取り出す
Write-Host 'ログを読み込み、解析しています（大きいログは数分かかることがあります）...'
$logText = Read-TextFile -Path $LogPath -Kind $LogEncoding
$logLines = $logText.Split([char]10)
$entries = New-Object 'System.Collections.Generic.List[object]'
$entryMap = New-Object 'System.Collections.Generic.Dictionary[string,object]'
$execCount = 0
$hasTimestamp = 0
$sqlExpect = 0
$pendingEn = $null
$pendingTime = $null
for ($ln = 0; $ln -lt $logLines.Length; $ln++) {
    $raw = $logLines[$ln].TrimEnd([char]13)
    if ($raw.Length -eq 0) { $sqlExpect = 0; continue }
    $ts = ''
    $rest = $raw
    $mt = $tsRe.Match($raw)
    if ($mt.Success) {
        $ts = $mt.Groups['ts'].Value
        $rest = $mt.Groups['rest'].Value
        $hasTimestamp++
    }
    $curTime = $null
    $curParsed = $false
    # 直前のコマンド行の時刻と、この行の時刻の差（≒入力にかかった時間）
    if ($null -ne $pendingEn) {
        $curTime = ConvertTo-LogTime $ts
        $curParsed = $true
        if ($null -ne $pendingTime -and $null -ne $curTime) {
            $gap = ($curTime - $pendingTime).TotalSeconds
            if ($gap -ge 0) {
                $pendingEn.GapKnown++
                if ($gap -lt $ShortGapSec) { $pendingEn.Short++ }
            }
        }
        $pendingEn = $null
    }
    $text = ConvertTo-CleanLine $rest
    $cmd = $null
    $m1 = $shRe.Match($text)
    if ($m1.Success) {
        $cmd = $m1.Groups['cmd'].Value
        $sqlExpect = 0
    }
    else {
        $m2 = $sqlRe.Match($text)
        if ($m2.Success) {
            $cmd = $m2.Groups['cmd'].Value
            $sqlExpect = 2
        }
        elseif ($sqlExpect -gt 0) {
            $m3 = $contRe.Match($text)
            if ($m3.Success -and [int]$m3.Groups['n'].Value -eq $sqlExpect) {
                $cmd = $m3.Groups['cmd'].Value
                $sqlExpect++
            }
            else { $sqlExpect = 0 }
        }
    }
    if ($null -ne $cmd) {
        $c = ([regex]::Replace($cmd, '\s+', ' ')).Trim()
        if ($c.Length -gt 0) {
            $execCount++
            $key = Get-Key $c
            if (-not $entryMap.ContainsKey($key)) {
                $timeText = $ts
                if ($timeText -eq '') { $timeText = '時刻なし' }
                $newEn = [pscustomobject]@{
                    Key      = $key
                    Display  = (Get-MaskedText $c)
                    Time     = $timeText
                    Line     = $ln + 1
                    Count    = 0
                    Short    = 0
                    GapKnown = 0
                }
                $entryMap[$key] = $newEn
                [void]$entries.Add($newEn)
            }
            $en = $entryMap[$key]
            $en.Count = $en.Count + 1
            if (-not $curParsed) { $curTime = ConvertTo-LogTime $ts }
            $pendingEn = $en
            $pendingTime = $curTime
        }
    }
}

# Excel で開いたとき、= + - @ で始まるセルが数式として解釈されないよう、先頭に空白を1つ付ける
function Protect-Cell {
    param([string]$s)
    $t = $s.Replace("`t", ' ')
    if ($t.Length -gt 0 -and '=+-@'.IndexOf($t[0]) -ge 0) { return (' ' + $t) }
    return $t
}

# ---------------------------------------------------------------- 区分の判定
Write-Host '手順書と照合しています...'
$rows = New-Object 'System.Collections.Generic.List[string]'
$nA = 0
$nB = 0
$nC = 0
$nCheck = 0
$nShort = 0
foreach ($en in $entries) {
    $kind = ''
    $procN = 0
    $corr = ''
    if ($pCount.ContainsKey($en.Key)) {
        $procN = $pCount[$en.Key]
        if ($en.Count -gt $procN) { $kind = 'C 回数超過'; $corr = $en.Display; $nC++ }
        else { continue }
    }
    else {
        foreach ($pp in $pPatterns) {
            if ($pp.Re.IsMatch($en.Display)) { $kind = 'B 可変部のみ相違'; $corr = $pp.Text; break }
        }
        if ($kind -eq '') { $kind = 'A 手順書に無い'; $nA++ } else { $nB++ }
    }
    $notes = New-Object 'System.Collections.Generic.List[string]'
    if ($checkRe.IsMatch($en.Display)) { [void]$notes.Add('確認系'); $nCheck++ }
    if ($en.GapKnown -gt 0 -and $en.Short -gt 0) {
        [void]$notes.Add('入力間隔が短い ' + $en.Short + '/' + $en.GapKnown + '回（@実行のecho・貼り付けの可能性）')
        $nShort++
    }
    $cols = @($kind, $en.Time, [string]$en.Line, [string]$en.Count, [string]$procN, ($notes -join ' / '), (Protect-Cell $en.Display), (Protect-Cell $corr))
    [void]$rows.Add(($cols -join "`t"))
}

# ---------------------------------------------------------------- 追記（上書きはしない）
$sb = New-Object System.Text.StringBuilder
[void]$sb.Append('# 実行 ' + [datetime]::Now.ToString('yyyy-MM-dd HH:mm') + '  手順書=' + [System.IO.Path]::GetFileName($ProcedurePath) + '  ログ=' + [System.IO.Path]::GetFileName($LogPath) + "`r`n")
[void]$sb.Append((@('区分', '時刻', 'ログ行', '回数', '手順書の回数', '備考', 'コマンド', '手順書の対応行') -join "`t") + "`r`n")
foreach ($r in $rows) { [void]$sb.Append($r + "`r`n") }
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

# ---------------------------------------------------------------- 件数だけ画面に表示（コマンドの内容は表示しない）
Write-Host ('ログの実行コマンド      : ' + $execCount + ' 行（重複を除くと ' + $entries.Count + '）')
Write-Host ('タイムスタンプを認識した行: ' + $hasTimestamp + ' / ' + $logLines.Length)
Write-Host ('手順書のコマンド行      : ' + $procLineCount + '（重複を除くと ' + $pCount.Count + '）')
Write-Host ('出力した行（重複除く）  : ' + $rows.Count)
Write-Host ('  A 手順書に無い        : ' + $nA)
Write-Host ('  B 可変部のみ相違      : ' + $nB)
Write-Host ('  C 回数超過            : ' + $nC)
Write-Host ('  （うち確認系 ' + $nCheck + '、入力間隔が短い ' + $nShort + '）')
Write-Host ('追記先: ' + $fullOut)
if ($execCount -eq 0) {
    Write-Host 'ログからコマンドを1つも取り出せなかった。プロンプトの形式が想定と違う可能性がある（-ShellPromptRegex で指定できる）。'
}
