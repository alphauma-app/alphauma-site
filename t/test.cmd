@echo off
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText('%~f0',[Text.Encoding]::UTF8);& ([scriptblock]::Create($s.Substring($s.LastIndexOf('#'+'PS'+'#')+4)))"
exit /b
#PS#
$ErrorActionPreference='Stop'
try{[Console]::OutputEncoding=[Text.Encoding]::UTF8}catch{}
try{$Host.UI.RawUI.WindowTitle='alphaUMa 設備測試（只查詢，不會吐錢）'}catch{}
# ---- 能送的只有下面這幾種「查詢」；沒有任何吐鈔、退幣、收鈔、重設的指令。
function Hex($b){if(!$b){return ''};(@($b)|ForEach-Object{$_.ToString('X2')})-join ' '}
function Bytes([string]$h){[byte[]]@($h.Trim() -split '\s+'|ForEach-Object{[Convert]::ToByte($_,16)})}
function Ssp([int]$addr,[int]$seq,[byte[]]$data){
  $body=[byte[]](@([byte]($addr -bor $seq),[byte]$data.Length)+$data);$crc=0xFFFF
  foreach($x in $body){$crc=$crc -bxor ([int]$x*256);for($i=0;$i -lt 8;$i++){if($crc -band 0x8000){$crc=(($crc*2) -bxor 0x8005) -band 0xFFFF}else{$crc=($crc*2) -band 0xFFFF}}}
  $all=@($body)+@([byte]($crc -band 255),[byte]([math]::Floor($crc/256)));$out=@([byte]0x7F);foreach($x in $all){$out+=[byte]$x;if($x -eq 0x7F){$out+=[byte]0x7F}};[byte[]]$out}
if(!(Test-Path variable:Fake)){$Fake=$null}
function OpenPort($name,$baud,$parity,$stop){if($Fake){return & $Fake $name $baud $parity};$p=New-Object IO.Ports.SerialPort $name,$baud,$parity,8,$stop;$p.ReadTimeout=100;$p.WriteTimeout=500;$p.DtrEnable=$true;$p.RtsEnable=$true;$p.Open();$p}
function ReadAll($p,[int]$ms){$b=New-Object Collections.Generic.List[byte];$end=(Get-Date).AddMilliseconds($ms);while((Get-Date) -lt $end){$n=$p.BytesToRead;if($n -gt 0){$t=New-Object byte[] $n;$g=$p.Read($t,0,$n);for($i=0;$i -lt $g;$i++){$b.Add($t[$i])};$q=(Get-Date).AddMilliseconds(120);if($q -lt $end){$end=$q}}else{Start-Sleep -Milliseconds 15}};,$b.ToArray()}
function Ask($p,[byte[]]$q,[int]$ms=350){$p.DiscardInBuffer();$p.Write($q,0,$q.Length);,(ReadAll $p $ms)}
function SspData($r){$l=@($r);for($i=0;$i -lt $l.Count-5;$i++){if($l[$i] -eq 0x7F){$n=$l[$i+2];if($i+3+$n -le $l.Count -and $n -gt 0 -and $l[$i+3] -eq 0xF0){return ,([byte[]]@($l[($i+3)..($i+2+$n)]))}}};,$null}
$log=New-Object Collections.Generic.List[string]
function Say($t,$c='White'){Write-Host $t -ForegroundColor $c;$log.Add((Get-Date -Format 'HH:mm:ss')+' '+$t)}
function Note($t){$log.Add((Get-Date -Format 'HH:mm:ss')+'   '+$t)}
$NDQ=Bytes '01 10 00 11 00 22'
$NDS=@{0='正常';1='沒有鈔票';2='鈔票快沒了';3='卡鈔';4='鈔票太長';5='鈔票沒出來';6='感應器有問題';7='重疊兩張';8='馬達有問題';9='出鈔中';10='感應器校正中';11='檢查碼錯';12='電壓太低'}
function NdText($r){$l=@($r);for($i=0;$i -le $l.Count-6;$i++){if($l[$i] -eq 1 -and $l[$i+1] -eq 1 -and ((($l[$i]+$l[$i+1]+$l[$i+2]+$l[$i+3]+$l[$i+4]) -band 255) -eq $l[$i+5])){$s=[int]$l[$i+3];if($NDS.ContainsKey($s)){return $NDS[$s]};return ('狀態 '+$s.ToString('X2'))}};$null}
# 問一個埠是誰。回傳 @{who;how;info}
function Probe($name){
  $r=@{port=$name;who='';how='';info='';busy=$false}
  $say={param($k,$q,$a)Note ("$name $k 送 "+(Hex $q)+' 收 '+$(if(@($a).Count){Hex $a}else{'（沒有）'}))}
  try{$p=OpenPort $name 9600 'None' 'Two'}catch{$r.busy=$true;$r.info=$_.Exception.InnerException.Message;if(!$r.info){$r.info=$_.Exception.Message};Note "$name 打不開 $($r.info)";return $r}
  try{
    foreach($a in 0x10,0x00){
      $q=Ssp $a 0x80 (Bytes '11');$x=Ask $p $q;& $say 'SSP 同步' $q $x
      if((SspData $x)){
        $q=Ssp $a 0 (Bytes '05');$y=Ask $p $q 700;& $say 'SSP 型號' $q $y;$d=SspData $y
        $r.how="ssp$a";$r.who=if($a -eq 0x10){'找零機 Smart Hopper'}else{'紙鈔機（Innovative）'}
        if($d -and $d.Length -ge 9){$r.info='韌體 '+[Text.Encoding]::ASCII.GetString($d,2,4)+' 幣別 '+[Text.Encoding]::ASCII.GetString($d,6,3)}
        return $r}
    }
  }finally{try{$p.Close()}catch{}}
  Start-Sleep -Milliseconds 80
  try{$p=OpenPort $name 9600 'Even' 'One'}catch{return $r}
  try{
    $x=Ask $p $NDQ 500;& $say '出鈔機狀態' $NDQ $x;$t=NdText $x
    if($t){$r.who='出鈔機 NDE1000';$r.how='nd';$r.info=$t;return $r}
    if(@($x).Count){$r.info='有回應，看不懂：'+(Hex $x)}
    $q=Bytes '0C';$x=Ask $p $q 400;& $say '收鈔機狀態' $q $x
    if(@($x).Count -and (@($x)[-1] -in 0x3E,0x5E)){$r.who='收鈔機（ICT）';$r.how='listen';$r.info=if(@($x)[-1] -eq 0x3E){'開放收鈔'}else{'目前不收鈔'};return $r}
    if(@($x).Count -and !$r.info){$r.info='有回應，看不懂：'+(Hex $x)}
  }finally{try{$p.Close()}catch{}}
  try{$p=OpenPort $name 9600 'None' 'One'}catch{return $r}
  try{
    $q=Bytes '02 00 01 FE FF';$x=Ask $p $q;& $say '投幣器點名' $q $x;$h=Hex $x
    if($h -match '01 00 02 00 FD'){$r.who='投幣器（ccTalk）';$r.how='cc';return $r}
  }finally{try{$p.Close()}catch{}}
  foreach($b in 9600,19200,38400,115200){
    try{$p=OpenPort $name $b 'None' 'One'}catch{continue}
    try{$q=Bytes '10 04 01';$x=Ask $p $q 250;& $say "印表機狀態 $b" $q $x
      if(@($x).Count -eq 1 -and (($x[0] -band 0x93) -eq 0x12)){$r.who='印表機';$r.how='';$r.info="速度 $b";return $r}
      if(@($x).Count -and !$r.info){$r.info="有回應（$b），看不懂："+(Hex $x)}
    }finally{try{$p.Close()}catch{}}
  }
  $r}
function SaveLog{$f=Join-Path ([Environment]::GetFolderPath('Desktop')) ('設備測試 '+(Get-Date -Format 'MMdd-HHmmss')+'.txt');try{[IO.File]::WriteAllLines($f,$log,(New-Object Text.UTF8Encoding $true));$f}catch{''}}
function Main([int]$secs=300){
  Say 'alphaUMa 設備測試　只查詢，不會吐錢' 'Cyan'
  $ports=@($(if($Fake){$FakePorts}else{[IO.Ports.SerialPort]::GetPortNames()})|Sort-Object {[int]($_ -replace '\D','')} -Unique)
  Say ("找到 $($ports.Count) 個埠，一個一個問，約一分鐘…");Write-Host ''
  $all=@();foreach($n in $ports){Write-Host "  $n …" -NoNewline;$r=Probe $n;$all+=$r;Write-Host "`r" -NoNewline
    if($r.busy){Say "  $n　被別的程式用著" 'Yellow'}elseif($r.who){Say "  $n　$($r.who)　$($r.info)" 'Green'}elseif($r.info){Say "  $n　$($r.info)" 'Magenta'}else{Say "  $n　沒有回答" 'DarkGray'}}
  Write-Host ''
  if(@($all|Where-Object{$_.busy}).Count){Say '有的埠被用著：請先關掉古吉的售票程式，再點這個檔一次。' 'Yellow'}
  Say '【第一步】請把上面這一段拍照傳給我。' 'Cyan'
  Say '【第二步】現在放一張鈔票、再投一個硬幣，哪個埠有動靜會顯示在下面。' 'Cyan'
  Write-Host '（按 Q 結束）';Write-Host ''
  $w=@();foreach($r in $all){if($r.busy){continue};try{$par='Even';$st='One';if($r.how -like 'ssp*'){$par='None';$st='Two'}elseif($r.how -eq 'cc'){$par='None'};$w+=@{r=$r;p=(OpenPort $r.port 9600 $par $st);last='';seq=0;miss=0;gone=$false}}catch{}}
  $end=(Get-Date).AddSeconds($secs);$next=Get-Date
  try{while((Get-Date) -lt $end){
    try{if([Console]::KeyAvailable -and [Console]::ReadKey($true).Key -eq 'Q'){break}}catch{}
    $poll=(Get-Date) -ge $next;if($poll){$next=(Get-Date).AddMilliseconds(1200)}
    foreach($x in $w){$n=$x.r.port;try{
      if($x.r.how -like 'ssp*'){if(!$poll){continue}
        $a=[int]($x.r.how.Substring(3));$x.seq=0x80-$x.seq;$d=SspData (Ask $x.p (Ssp $a $x.seq (Bytes '07')) 300);$h=if($d){Hex $d}else{$null}
      }elseif($x.r.how -eq 'nd'){if(!$poll){continue};$h=NdText (Ask $x.p $NDQ 300)}
      else{if($x.p.BytesToRead -gt 0){Say "  $n　有動靜：$(Hex (ReadAll $x.p 300))" 'Green'};continue}
      if($null -eq $h){$x.miss++;if($x.miss -eq 3 -and !$x.gone){$x.gone=$true;Say "  $n　$($x.r.who) 斷線了" 'Yellow'}}
      else{if($x.gone){$x.gone=$false;Say "  $n　$($x.r.who) 又接上了" 'Green'};$x.miss=0;if($x.last -and $h -ne $x.last){Say "  $n　$($x.r.who) 有變化：$h" 'Green'};$x.last=$h}
    }catch{if(!$x.gone){$x.gone=$true;Say "  $n　被拔掉了" 'Yellow'}}}
    Start-Sleep -Milliseconds 40}
  }finally{foreach($x in $w){try{$x.p.Close()}catch{}}}
  $f=SaveLog;if($f){Say "紀錄存在桌面：$(Split-Path $f -Leaf)" 'Cyan'}}

try{Main}catch{Write-Host $_ -ForegroundColor Red;[void](SaveLog)}
Write-Host '';Write-Host '按 Enter 關閉';[void](Read-Host)
