@echo off
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText('%~f0',[Text.Encoding]::UTF8);& ([scriptblock]::Create($s.Substring($s.LastIndexOf('#'+'PS'+'#')+4)))"
exit /b
#PS#
$ErrorActionPreference='Stop'
try{[Console]::OutputEncoding=[Text.Encoding]::UTF8}catch{}
try{$Host.UI.RawUI.WindowTitle='alphaUMa 出鈔機測試（只查狀態，不會吐錢）'}catch{}
# ---- 能送的只有下面這幾種「查詢」；沒有任何吐鈔、退幣、收鈔、重設的指令。
function Hex($b){if($null -eq $b -or @($b).Count -eq 0){return ''};(@($b)|ForEach-Object{$_.ToString('X2')})-join ' '}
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
function SaveLog{$f=Join-Path ([Environment]::GetFolderPath('Desktop')) ('出鈔機測試 '+(Get-Date -Format 'MMdd-HHmmss')+'.txt');try{[IO.File]::WriteAllLines($f,$log,(New-Object Text.UTF8Encoding $true));$f}catch{''}}

# 這個檔只會送「查狀態」：01 10 機號 11 00 檢查碼。出鈔是 10、重設是 12，這裡沒有。
function Ask5($par,$baud,$m){[byte[]]$q=1,0x10,$m,0x11,0,((0x22+$m) -band 255);$p=OpenPort 'COM5' $baud $par 'One';try{Start-Sleep -Milliseconds 60;$x=Ask $p $q 600;Note ("$baud $par 機號$m 送 "+(Hex $q)+' 收 '+$(if(@($x).Count){Hex $x}else{'（沒有）'}));,$x}finally{$p.Close()}}
function Main{
  Say 'alphaUMa 出鈔機測試　只查狀態，不會吐錢' 'Cyan'
  try{$p=OpenPort 'COM5' 9600 'Even' 'One'}catch{$e=$_.Exception;while($e.InnerException){$e=$e.InnerException};Say "COM5 打不開：$($e.Message)" 'Yellow';Say '請先在工作管理員結束「Hopper」，再點這個檔一次。' 'Yellow';return}
  try{Say '先聽五秒，看它會不會自己說話…';$x=ReadAll $p 5000;if(@($x).Count){Say "  聽到：$(Hex $x)" 'Green'}else{Say '  沒有'  'DarkGray'}}finally{$p.Close()}
  Say '開始查狀態，約一分鐘…';$hit=0
  foreach($par in 'Even','None','Odd'){foreach($baud in 9600,19200,4800,38400){foreach($m in 0,1){
    try{$x=Ask5 $par $baud $m}catch{Note "$baud $par 出錯 $($_.Exception.Message)";continue}
    if(@($x).Count){$hit++;$t=NdText $x;if($t){Say "  成功！速度 $baud　格式 $par　機號 $m　狀態：$t　$(Hex $x)" 'Green';Say '可以了，請拍照。' 'Cyan';[void](SaveLog);return};Say "  $baud $par 機號$m 有回應：$(Hex $x)" 'Magenta'}}}}
  if(!$hit){Say '它都沒有回答，代表要用原廠自己的指令。' 'Yellow'}
  Say '請把這個畫面拍照傳給我。' 'Cyan';$f=SaveLog;if($f){Say "紀錄存在桌面：$(Split-Path $f -Leaf)" 'Cyan'}}

try{Main}catch{Write-Host $_ -ForegroundColor Red;[void](SaveLog)}
Write-Host '';Write-Host '按 Enter 關閉';[void](Read-Host)
