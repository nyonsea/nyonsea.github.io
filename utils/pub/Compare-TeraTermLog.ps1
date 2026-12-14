<#
.SYNOPSIS
    手順書のコマンドと、TeraTerm ログに記録された実行コマンドを比べ、パラメータが違うものを出力する。

.DESCRIPTION
    ・手順書（テキスト）の各行を「コマンド」として読み込む。
    ・TeraTerm ログから、プロンプトの後ろに打たれたコマンド行（シェル、SQL> 、SQL の継続行）を取り出す。
    ・手順書にそのままの形で存在しない実行コマンドのうち、手順書のどれかのコマンドとよく似ているもの
      （例：A=abcd11 が A=abcd01 になっている）を、次の形式で出力する。

          手順書コマンド ----> [コマンド実施時刻],[teraterm 実施コマンド]

    ・パスワードは比較から除き、出力では <PW> に置き換える
      （手順書の [接続PW] のような [...PW...] 、user/パスワード@接続先 、identified by パスワード）。
    ・ログの内容を、画面（コンソール）には表示しない。表示するのは件数だけ。

.PARAMETER ProcedurePath
    第1引数。手順書のテキストファイル名（既定 procedure.txt）。
    フルパスでなければ、このスクリプトと同じフォルダから読む。

.PARAMETER LogPath
    第2引数。TeraTerm ログのファイル名（既定 teraterm.log）。同じフォルダから読む。

.PARAMETER OutputPath
    第3引数。結果を書き出すファイル名（既定 result.txt。UTF-8 BOM 付き）。同じフォルダに出力する。
    同名のファイルがあれば上書きする。

.PARAMETER Threshold
    似ているとみなす度合い（0.3～1.0。既定 0.6）。小さいほど、違いの大きいものも拾う。

.PARAMETER IgnoreCase
    大文字小文字を区別しない（既定は区別する）。

.PARAMETER ShowNotFound
    手順書にあるのに、ログに同じものも似たものも見つからないコマンドを、結果の後ろに追加で出力する。

.PARAMETER ShowExtra
    手順書にない（または手順書の順序・回数に対応しない）実行コマンドを、結果の後ろに追加で出力する。
    手順書とログのコマンドを並び順で突き合わせ（LCS）、対応づかなかったログ側のコマンドが対象。
    例：DB01 だけのはずが DB02、DB03 にも実施された場合。手順外の確認コマンド（pwd など）も出る。

.PARAMETER TermWidth
    TeraTerm の端末の桁数（例 80、120）。長いコマンドが折り返されたログで、行の途中の CR を正しく扱うために使う。
    0（既定）は、桁数を考慮しない。

.PARAMETER ProcedureEncoding
    手順書の文字コード（auto／utf8／sjis／utf16）。既定は auto（BOM、UTF-8、Shift_JIS の順に判定）。

.PARAMETER LogEncoding
    ログの文字コード（auto／utf8／sjis／utf16）。既定は auto。

.PARAMETER TimestampRegex
    ログ行頭のタイムスタンプの正規表現を、自分で指定する場合に使う。
    名前付きグループ ts（時刻）と rest（残りの文字列）が必要。

.PARAMETER ShellPromptRegex
    シェルのプロンプトの正規表現を、自分で指定する場合に使う。名前付きグループ cmd（打ったコマンド）が必要。

.PARAMETER SqlPromptRegex
    SQL のプロンプトの正規表現を、自分で指定する場合に使う。名前付きグループ cmd が必要。

.EXAMPLE
    .\Compare-TeraTermLog.ps1
    （同じフォルダの procedure.txt と teraterm.log を比べ、result.txt に出力）

.EXAMPLE
    .\Compare-TeraTermLog.ps1 手順書.txt ログ.log 結果.txt -ShowExtra

.EXAMPLE
    .\Compare-TeraTermLog.ps1 procedure.txt teraterm.log result.txt -Threshold 0.5 -ShowNotFound

.NOTES
    ・TeraTerm のタイムスタンプは「その行の最初の文字が現れた時刻」。コマンドは、プロンプトが表示された時刻になり、
      Enter を押した時刻ではない。
    ・タイムスタンプを付けずに取ったログは、時刻の代わりに「時刻なし(ログ行 N)」と出力する。
    ・Windows PowerShell 5.1 と PowerShell 7 で動く作りにしてある。このファイルは UTF-8（BOM 付き）で保存すること。
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$ProcedurePath = 'procedure.txt',
    [Parameter(Position = 1)][string]$LogPath = 'teraterm.log',
    [Parameter(Position = 2)][string]$OutputPath = 'result.txt',
    [ValidateRange(0.3, 1.0)][double]$Threshold = 0.6,
    [switch]$IgnoreCase,
    [switch]$ShowNotFound,
    [switch]$ShowExtra,
    [ValidateSet('auto', 'utf8', 'sjis', 'utf16')][string]$ProcedureEncoding = 'auto',
    [ValidateSet('auto', 'utf8', 'sjis', 'utf16')][string]$LogEncoding = 'auto',
    [string]$TimestampRegex = '',
    [string]$ShellPromptRegex = '',
    [string]$SqlPromptRegex = '',
    [ValidateRange(0, 1000)][int]$TermWidth = 0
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

# ---------------------------------------------------------------- 入出力パスの確認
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
    $bytes = [System.IO.File]::ReadAllBytes($Path)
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
$contPattern = '^\s*(?<n>\d{1,4})\s{1,2}(?<cmd>.*)$'
if ($TimestampRegex -ne '') { $tsPattern = $TimestampRegex }
if ($ShellPromptRegex -ne '') { $shPattern = $ShellPromptRegex }
if ($SqlPromptRegex -ne '') { $sqlPattern = $SqlPromptRegex }
$tsRe = New-Object System.Text.RegularExpressions.Regex($tsPattern)
$shRe = New-Object System.Text.RegularExpressions.Regex($shPattern)
$sqlRe = New-Object System.Text.RegularExpressions.Regex($sqlPattern)
$contRe = New-Object System.Text.RegularExpressions.Regex($contPattern)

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

# ---------------------------------------------------------------- 比較用の文字列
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

function Get-Tokens {
    param([string]$key)
    $list = New-Object 'System.Collections.Generic.List[string]'
    foreach ($tk in [regex]::Split($key, '[\s=,;()\x27"/@:\\]+')) {
        if ($tk -ne '') { $list.Add($tk) }
    }
    return , $list
}

function Get-EditDistance {
    param([string]$a, [string]$b, [int]$max)
    $n = $a.Length
    $m = $b.Length
    if ([math]::Abs($n - $m) -gt $max) { return $max + 1 }
    if ($n -eq 0) { return $m }
    if ($m -eq 0) { return $n }
    $ca = New-Object 'int[]' $n
    $cb = New-Object 'int[]' $m
    for ($x = 0; $x -lt $n; $x++) { $ca[$x] = [int]$a[$x] }
    for ($x = 0; $x -lt $m; $x++) { $cb[$x] = [int]$b[$x] }
    $prev = New-Object 'int[]' ($m + 1)
    $cur = New-Object 'int[]' ($m + 1)
    for ($j = 0; $j -le $m; $j++) { $prev[$j] = $j }
    for ($i = 1; $i -le $n; $i++) {
        $cur[0] = $i
        $rowMin = $i
        $ai = $ca[$i - 1]
        for ($j = 1; $j -le $m; $j++) {
            $cost = 1
            if ($ai -eq $cb[$j - 1]) { $cost = 0 }
            $v = $prev[$j - 1] + $cost
            $y = $prev[$j] + 1
            if ($y -lt $v) { $v = $y }
            $y = $cur[$j - 1] + 1
            if ($y -lt $v) { $v = $y }
            $cur[$j] = $v
            if ($v -lt $rowMin) { $rowMin = $v }
        }
        if ($rowMin -gt $max) { return $max + 1 }
        $tmp = $prev
        $prev = $cur
        $cur = $tmp
    }
    return $prev[$m]
}

# ---------------------------------------------------------------- 手順書の読み込み
$procText = Read-TextFile -Path $ProcedurePath -Kind $ProcedureEncoding
$procLines = $procText.Split([char]10)
$pDict = New-Object 'System.Collections.Generic.Dictionary[string,object]'
$pList = New-Object 'System.Collections.Generic.List[object]'
$procCount = 0
$pSeq = New-Object 'System.Collections.Generic.List[string]'
for ($i = 0; $i -lt $procLines.Length; $i++) {
    $t = $procLines[$i].TrimEnd([char]13).Trim()
    if ($t.Length -eq 0) { continue }
    if ($t -notmatch '[A-Za-z0-9]') { continue }
    $m1 = $shRe.Match($t)
    if ($m1.Success) { $t = $m1.Groups['cmd'].Value.Trim() }
    else {
        $m2 = $sqlRe.Match($t)
        if ($m2.Success) { $t = $m2.Groups['cmd'].Value.Trim() }
    }
    if ($t.Length -eq 0) { continue }
    $key = Get-Key $t
    if ($key.Length -eq 0) { continue }
    $procCount++
    [void]$pSeq.Add($key)
    if (-not $pDict.ContainsKey($key)) {
        $toks = Get-Tokens $key
        $first = ''
        if ($toks.Count -gt 0) { $first = $toks[0] }
        $obj = [pscustomobject]@{
            Text     = (Get-MaskedText $t)
            Key      = $key
            First    = $first
            Seen     = $false
            Referred = $false
        }
        $pDict[$key] = $obj
        [void]$pList.Add($obj)
    }
}

# ---------------------------------------------------------------- ログから実行コマンドを取り出す
Write-Host 'ログを読み込み、解析しています（大きいログは数分かかることがあります）...'
$logText = Read-TextFile -Path $LogPath -Kind $LogEncoding
$logLines = $logText.Split([char]10)
$execList = New-Object 'System.Collections.Generic.List[object]'
$sqlExpect = 0
$hasTimestamp = 0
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
        $cmd = $cmd.Trim()
        if ($cmd.Length -gt 0) {
            $key = Get-Key $cmd
            if ($key.Length -gt 0) {
                $timeText = $ts
                if ($timeText -eq '') { $timeText = '時刻なし(ログ行 ' + ($ln + 1) + ')' }
                [void]$execList.Add([pscustomobject]@{
                        LineNo  = $ln + 1
                        Time    = $timeText
                        Display = (Get-MaskedText $cmd)
                        Key     = $key
                    })
            }
        }
    }
}

# ---------------------------------------------------------------- 比較
Write-Host 'コマンドを比較しています...'
$matchedCount = 0
$unmatched = New-Object 'System.Collections.Generic.Dictionary[string,object]'   # 手順書にない実行コマンド（キー単位）
foreach ($e in $execList) {
    if ($pDict.ContainsKey($e.Key)) {
        $pDict[$e.Key].Seen = $true
        $matchedCount++
    }
    elseif (-not $unmatched.ContainsKey($e.Key)) {
        $unmatched[$e.Key] = $null
    }
}

$bestOf = New-Object 'System.Collections.Generic.Dictionary[string,object]'
foreach ($ekey in @($unmatched.Keys)) {
    $et = Get-Tokens $ekey
    if ($et.Count -eq 0) { continue }
    $first = $et[0]
    $best = $null
    $bestSim = 0.0
    foreach ($p in $pList) {
        $thr = $Threshold
        if ($p.First -cne $first) { $thr = [math]::Max($Threshold, 0.85) }
        $maxLen = [math]::Max($ekey.Length, $p.Key.Length)
        $maxD = [int][math]::Floor((1.0 - $thr) * $maxLen)
        if ([math]::Abs($ekey.Length - $p.Key.Length) -gt $maxD) { continue }
        $d = Get-EditDistance $ekey $p.Key $maxD
        if ($d -le $maxD) {
            $sim = 1.0 - ($d / $maxLen)
            if ($sim -gt $bestSim) { $bestSim = $sim; $best = $p }
        }
    }
    if ($null -ne $best) {
        $bestOf[$ekey] = $best
        $best.Referred = $true
    }
}

# ---------------------------------------------------------------- 並び順の突き合わせ（-ShowExtra）
$extraList = New-Object 'System.Collections.Generic.List[object]'
$extraSkipped = $false
if ($ShowExtra) {
    $n = $pSeq.Count
    $m = $execList.Count
    if ($n -gt 0 -and $m -gt 0 -and ([double]$n * [double]$m) -le 50000000) {
        $ids = New-Object 'System.Collections.Generic.Dictionary[string,int]'
        $pa = New-Object 'int[]' $n
        $ea = New-Object 'int[]' $m
        for ($i = 0; $i -lt $n; $i++) {
            $k = $pSeq[$i]
            if (-not $ids.ContainsKey($k)) { $ids[$k] = $ids.Count + 1 }
            $pa[$i] = $ids[$k]
        }
        for ($j = 0; $j -lt $m; $j++) {
            $k = $execList[$j].Key
            if ($ids.ContainsKey($k)) { $ea[$j] = $ids[$k] } else { $ea[$j] = 0 }
        }
        $w = $m + 1
        $dp = New-Object 'int[]' (($n + 1) * $w)
        for ($i = 1; $i -le $n; $i++) {
            $pv = $pa[$i - 1]
            $row = $i * $w
            $up = ($i - 1) * $w
            for ($j = 1; $j -le $m; $j++) {
                if ($pv -eq $ea[$j - 1]) { $dp[$row + $j] = $dp[$up + $j - 1] + 1 }
                else {
                    $a1 = $dp[$up + $j]
                    $b1 = $dp[$row + $j - 1]
                    if ($a1 -ge $b1) { $dp[$row + $j] = $a1 } else { $dp[$row + $j] = $b1 }
                }
            }
        }
        $aligned = New-Object 'bool[]' $m
        $i = $n
        $j = $m
        while ($i -gt 0 -and $j -gt 0) {
            if ($pa[$i - 1] -eq $ea[$j - 1]) { $aligned[$j - 1] = $true; $i--; $j-- }
            elseif ($dp[($i - 1) * $w + $j] -ge $dp[$i * $w + $j - 1]) { $i-- }
            else { $j-- }
        }
        for ($j = 0; $j -lt $m; $j++) {
            if (-not $aligned[$j] -and -not $bestOf.ContainsKey($execList[$j].Key)) {
                [void]$extraList.Add($execList[$j])
            }
        }
    }
    else { $extraSkipped = $true }
}

# ---------------------------------------------------------------- 出力
$out = New-Object 'System.Collections.Generic.List[string]'
[void]$out.Add('# 手順書コマンド ----> [コマンド実施時刻],[teraterm 実施コマンド]')
$diffCount = 0
foreach ($e in $execList) {
    if ($bestOf.ContainsKey($e.Key)) {
        $p = $bestOf[$e.Key]
        [void]$out.Add($p.Text + ' ----> [' + $e.Time + '],[' + $e.Display + ']')
        $diffCount++
    }
}
if ($diffCount -eq 0) { [void]$out.Add('# パラメータが手順書と異なるコマンドは検出されなかった（しきい値 ' + $Threshold + '）') }

if ($ShowExtra) {
    [void]$out.Add('# ---- 手順書に該当なし、または手順書の順序・回数に対応しない実行コマンド ----')
    if ($extraSkipped) { [void]$out.Add('# 件数が多すぎて突き合わせできなかった') }
    foreach ($e in $extraList) {
        [void]$out.Add('(手順書に該当なし) ----> [' + $e.Time + '],[' + $e.Display + ']')
    }
}

$notFoundCount = 0
if ($ShowNotFound) {
    [void]$out.Add('# ---- 手順書にあるが、ログに同じもの・似たものが見つからないコマンド ----')
    foreach ($p in $pList) {
        if (-not $p.Seen -and -not $p.Referred) {
            [void]$out.Add($p.Text + ' ----> [未検出],[TeraTerm ログに該当するコマンドなし]')
            $notFoundCount++
        }
    }
}

[System.IO.File]::WriteAllLines($fullOut, $out.ToArray(), (New-Object System.Text.UTF8Encoding($true)))

# ---------------------------------------------------------------- 件数だけ画面に表示（コマンドの内容は表示しない）
Write-Host ('手順書のコマンド行      : ' + $procCount + '（重複を除くと ' + $pList.Count + '）')
Write-Host ('ログの実行コマンド行    : ' + $execList.Count + '（うち、手順書と同じもの ' + $matchedCount + '）')
Write-Host ('タイムスタンプを認識した行: ' + $hasTimestamp + ' / ' + $logLines.Length)
Write-Host ('手順書と違う（似ている）: ' + $diffCount + ' 件')
if ($ShowExtra) { Write-Host ('手順書に該当なし        : ' + $extraList.Count + ' 件') }
if ($ShowNotFound) { Write-Host ('ログに見つからない      : ' + $notFoundCount + ' 件') }
Write-Host ('結果: ' + $fullOut)
if ($hasTimestamp -eq 0) {
    Write-Host 'ログにタイムスタンプが見つからなかったため、時刻はログ行番号で出力した（認識できない形式なら -TimestampRegex で指定）。'
}
