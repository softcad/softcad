<#
.SYNOPSIS
    NX5 UV Vision Inspection + ADAM I/O 모듈 통합 점검 스크립트 (미니 PC 현장용)

.DESCRIPTION
    1단계: ADAM 모듈 IP / 네트워크 환경 설정 및 검증
    2단계: NX5 UV Vision Inspection 실행 상태 및 리소스 점검

    ※ 반드시 점검 대상 미니 PC에서 "관리자 권한" PowerShell로 실행하십시오.

.EXAMPLE
    # 점검만 (아무것도 변경하지 않음)
    powershell -ExecutionPolicy Bypass -File .\Check-AiVision.ps1 -AdamIp 192.168.1.50

.EXAMPLE
    # PC NIC IP를 ADAM 대역으로 설정한 뒤 점검 (네트워크 설정을 변경함)
    powershell -ExecutionPolicy Bypass -File .\Check-AiVision.ps1 `
        -AdamIp 192.168.1.50 -SetLocalIp -LocalIp 192.168.1.10 -Prefix 24 -InterfaceAlias 'Ethernet'
#>

[CmdletBinding()]
param(
    # ADAM 모듈 IP (Advantech ADAM-6000 시리즈 공장 초기값은 10.0.0.1)
    [string]$AdamIp = '10.0.0.1',

    # Modbus TCP 포트 (표준 502)
    [int]$ModbusPort = 502,

    # Modbus Unit ID (ADAM-6000 시리즈는 보통 1)
    [int]$UnitId = 1,

    # NX5 설치 경로
    [string]$AppPath = 'C:\Program Files\NX5 UV Vision Inspection',

    # 프로세스 이름 매칭 키워드
    [string]$ProcessPattern = 'NX5|Vision|Inspection',

    # --- 아래는 네트워크를 "변경"하는 옵션 (기본 비활성) ---
    [switch]$SetLocalIp,
    [string]$LocalIp,
    [int]$Prefix = 24,
    [string]$InterfaceAlias = 'Ethernet'
)

$ErrorActionPreference = 'Continue'
$script:Fail = 0
$script:Warn = 0

function Section($t) { Write-Host ""; Write-Host ("=" * 72) -ForegroundColor DarkCyan; Write-Host "  $t" -ForegroundColor Cyan; Write-Host ("=" * 72) -ForegroundColor DarkCyan }
function OK   ($m) { Write-Host "  [정상] $m" -ForegroundColor Green }
function NG   ($m) { Write-Host "  [실패] $m" -ForegroundColor Red;    $script:Fail++ }
function WARN ($m) { Write-Host "  [주의] $m" -ForegroundColor Yellow; $script:Warn++ }
function INFO ($m) { Write-Host "  [정보] $m" -ForegroundColor Gray }

Write-Host ""
Write-Host "  NX5 UV Vision Inspection / ADAM I/O 현장 점검" -ForegroundColor White
Write-Host "  실행 시각 : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Host "  대상 PC   : $env:COMPUTERNAME"
Write-Host "  ADAM 대상 : ${AdamIp}:${ModbusPort} (Unit ID $UnitId)"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
           ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { WARN "관리자 권한이 아닙니다. 일부 항목(IP 설정, 서비스 조회)이 제한됩니다." }


# =====================================================================
Section "1-1. 미니 PC 네트워크 환경"
# =====================================================================

$nics = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -ne '127.0.0.1' }

if (-not $nics) {
    NG "활성 IPv4 주소가 없습니다. 랜케이블 / NIC 드라이버를 확인하십시오."
} else {
    foreach ($n in $nics) {
        $st = (Get-NetAdapter -InterfaceIndex $n.InterfaceIndex -ErrorAction SilentlyContinue)
        INFO ("{0,-22} {1}/{2}  링크={3}  속도={4}" -f `
              $n.InterfaceAlias, $n.IPAddress, $n.PrefixLength, $st.Status, $st.LinkSpeed)
        if ($st -and $st.Status -ne 'Up') { WARN "$($n.InterfaceAlias) 링크가 Up 상태가 아닙니다." }
    }
}


# =====================================================================
Section "1-2. ADAM 대역 IP 설정"
# =====================================================================

# ADAM IP와 같은 서브넷에 있는 로컬 주소가 있는지 확인
function Get-NetworkId([string]$ip, [int]$prefix) {
    $b = ([Net.IPAddress]::Parse($ip)).GetAddressBytes()
    [Array]::Reverse($b)
    $v = [BitConverter]::ToUInt32($b, 0)
    $mask = if ($prefix -eq 0) { 0 } else { [uint32]([uint32]::MaxValue -shl (32 - $prefix)) }
    return ($v -band $mask)
}

$sameSubnet = $nics | Where-Object {
    try { (Get-NetworkId $_.IPAddress $_.PrefixLength) -eq (Get-NetworkId $AdamIp $_.PrefixLength) }
    catch { $false }
}

if ($SetLocalIp) {
    if (-not $LocalIp) {
        NG "-SetLocalIp 를 사용하려면 -LocalIp 값을 반드시 지정해야 합니다."
    } elseif (-not $isAdmin) {
        NG "IP 변경에는 관리자 권한이 필요합니다. PowerShell을 '관리자 권한으로 실행'하십시오."
    } else {
        WARN "'$InterfaceAlias' 인터페이스 IP를 $LocalIp/$Prefix 로 변경합니다. (현재 원격 접속 중이라면 끊길 수 있음)"
        try {
            Get-NetIPAddress -InterfaceAlias $InterfaceAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
            New-NetIPAddress -InterfaceAlias $InterfaceAlias -IPAddress $LocalIp `
                             -PrefixLength $Prefix -ErrorAction Stop | Out-Null
            OK "IP 설정 완료: $InterfaceAlias -> $LocalIp/$Prefix"
            Start-Sleep -Seconds 3
        } catch {
            NG "IP 설정 실패: $($_.Exception.Message)"
        }
    }
} elseif ($sameSubnet) {
    OK ("ADAM($AdamIp)과 동일 서브넷의 로컬 IP 존재: " + (($sameSubnet | ForEach-Object { $_.IPAddress }) -join ', '))
} else {
    NG "ADAM($AdamIp)과 같은 서브넷에 있는 로컬 IP가 없습니다. 라우팅이 없으면 통신 불가입니다."
    INFO "해결: -SetLocalIp -LocalIp <같은대역주소> -InterfaceAlias '<NIC이름>' 옵션으로 재실행"
}


# =====================================================================
Section "1-3. ADAM 모듈 도달성 (Ping / ARP)"
# =====================================================================

$ping = Test-Connection -ComputerName $AdamIp -Count 4 -ErrorAction SilentlyContinue
if ($ping) {
    $rtt = ($ping | Measure-Object -Property ResponseTime -Average).Average
    OK ("Ping 응답 {0}/4, 평균 {1:N1} ms" -f $ping.Count, $rtt)
    if ($ping.Count -lt 4) { WARN "패킷 손실이 있습니다. 케이블/스위치 품질을 점검하십시오." }
    if ($rtt -gt 10)       { WARN "응답 지연이 큽니다(>10ms). 실시간 I/O 트리거에 영향을 줄 수 있습니다." }
} else {
    NG "Ping 무응답. ADAM 모듈 전원 / 랜케이블 / IP($AdamIp) 설정을 확인하십시오."
}

$arp = arp -a 2>$null | Select-String ([regex]::Escape($AdamIp))
if ($arp) {
    $mac = ($arp -split '\s+' | Where-Object { $_ -match '^([0-9a-f]{2}-){5}[0-9a-f]{2}$' }) | Select-Object -First 1
    INFO "ARP MAC: $mac"
    # Advantech OUI: 00-D0-C9
    if ($mac -and $mac.ToUpper().StartsWith('00-D0-C9')) { OK "Advantech 장비 MAC(OUI 00-D0-C9) 확인" }
    elseif ($mac) { WARN "MAC OUI가 Advantech(00-D0-C9)가 아닙니다. IP가 다른 장비에 중복 할당됐을 수 있습니다." }
} else {
    WARN "ARP 테이블에 $AdamIp 항목이 없습니다."
}


# =====================================================================
Section "1-4. Modbus TCP 포트 및 실제 레지스터 읽기"
# =====================================================================

$tcpOpen = $false
try {
    $c = New-Object Net.Sockets.TcpClient
    $ar = $c.BeginConnect($AdamIp, $ModbusPort, $null, $null)
    if ($ar.AsyncWaitHandle.WaitOne(3000, $false) -and $c.Connected) {
        $tcpOpen = $true; OK "TCP ${AdamIp}:${ModbusPort} 연결 성공"
    } else {
        NG "TCP ${AdamIp}:${ModbusPort} 연결 실패 (타임아웃). Modbus TCP 비활성 또는 방화벽 차단."
    }
    $c.Close()
} catch { NG "TCP 연결 오류: $($_.Exception.Message)" }

if ($tcpOpen) {
    # Modbus TCP ADU: [TxID(2)][Proto(2)=0][Len(2)][Unit(1)][FC(1)][Addr(2)][Qty(2)]
    # FC=0x01 Read Coils, 주소 0부터 8개 (ADAM-6050/6060 계열 DO 확인용)
    try {
        $cli = New-Object Net.Sockets.TcpClient
        $cli.SendTimeout = 3000; $cli.ReceiveTimeout = 3000
        $cli.Connect($AdamIp, $ModbusPort)
        $s = $cli.GetStream()

        $req = [byte[]](0x00,0x01, 0x00,0x00, 0x00,0x06, [byte]$UnitId, 0x01, 0x00,0x00, 0x00,0x08)
        $s.Write($req, 0, $req.Length); $s.Flush()

        $buf = New-Object byte[] 256
        $n = $s.Read($buf, 0, $buf.Length)

        if ($n -ge 9) {
            $fc = $buf[7]
            if ($fc -eq 0x01) {
                $bits = [Convert]::ToString($buf[9], 2).PadLeft(8, '0')
                OK "Modbus 응답 정상 (FC=0x01). Coil 0-7 상태: $bits"
            } elseif ($fc -band 0x80) {
                WARN "Modbus 예외 응답 (FC=0x$('{0:X2}' -f $fc), 코드=$($buf[8])). Unit ID 또는 주소 영역을 확인하십시오."
            } else {
                WARN "예상치 못한 Function Code: 0x$('{0:X2}' -f $fc)"
            }
        } else {
            NG "Modbus 응답이 없거나 너무 짧습니다 ($n bytes)."
        }
        $s.Close(); $cli.Close()
    } catch { NG "Modbus 통신 오류: $($_.Exception.Message)" }
}

# ADAM-6000 시리즈 웹 설정 페이지
foreach ($p in 80, 443) {
    $r = Test-NetConnection -ComputerName $AdamIp -Port $p -WarningAction SilentlyContinue -InformationLevel Quiet
    if ($r) { INFO "웹 설정 페이지 접근 가능: http$(if($p -eq 443){'s'})://$AdamIp" }
}


# =====================================================================
Section "2-1. NX5 UV Vision Inspection 실행 상태"
# =====================================================================

if (Test-Path $AppPath) {
    OK "설치 경로 확인: $AppPath"
    $exes = Get-ChildItem -Path $AppPath -Filter *.exe -Recurse -ErrorAction SilentlyContinue |
            Select-Object -First 10
    foreach ($e in $exes) {
        INFO ("실행파일: {0}  ({1:N1} MB, {2:yyyy-MM-dd})" -f $e.Name, ($e.Length/1MB), $e.LastWriteTime)
    }
} else {
    NG "설치 경로를 찾을 수 없습니다: $AppPath"
}

$procs = Get-Process -ErrorAction SilentlyContinue | Where-Object {
    $_.ProcessName -match $ProcessPattern -or
    ($_.Path -and $_.Path.StartsWith($AppPath, [StringComparison]::OrdinalIgnoreCase))
}

if ($procs) {
    foreach ($p in $procs) {
        $upSec = [int]((Get-Date) - $p.StartTime).TotalSeconds
        $mem   = [math]::Round($p.WorkingSet64 / 1MB, 1)
        OK ("실행 중: {0} (PID {1})  메모리 {2} MB  스레드 {3}  가동 {4}" -f `
            $p.ProcessName, $p.Id, $mem, $p.Threads.Count, [TimeSpan]::FromSeconds($upSec).ToString())

        if (-not $p.Responding) { NG "$($p.ProcessName) 이(가) 응답 없음(Not Responding) 상태입니다." }
        if ($mem -gt 4096)      { WARN "$($p.ProcessName) 메모리 사용량이 4GB를 초과했습니다. 메모리 누수 의심." }
        if ($upSec -lt 300)     { WARN "$($p.ProcessName) 가동 시간이 5분 미만입니다. 최근 재시작/크래시 가능성." }
    }

    # 앱이 실제로 ADAM과 세션을 유지 중인지
    $conn = Get-NetTCPConnection -ErrorAction SilentlyContinue |
            Where-Object { $_.RemoteAddress -eq $AdamIp -and $_.OwningProcess -in $procs.Id }
    if ($conn) {
        foreach ($cn in $conn) { OK "앱 -> ADAM 연결 유지 중: $($cn.LocalAddress):$($cn.LocalPort) -> $($cn.RemoteAddress):$($cn.RemotePort) [$($cn.State)]" }
    } else {
        WARN "NX5 프로세스가 $AdamIp 로 맺은 TCP 세션이 없습니다. 앱 내부 ADAM IP 설정을 확인하십시오."
    }
} else {
    NG "NX5 UV Vision Inspection 프로세스가 실행 중이지 않습니다."
}


# =====================================================================
Section "2-2. 앱 설정 파일 내 IP 확인"
# =====================================================================

if (Test-Path $AppPath) {
    $cfgs = Get-ChildItem -Path $AppPath -Include *.ini,*.xml,*.json,*.cfg,*.config -Recurse -ErrorAction SilentlyContinue
    if ($cfgs) {
        foreach ($c in $cfgs) {
            $hits = Select-String -Path $c.FullName -Pattern '\b\d{1,3}(\.\d{1,3}){3}\b' -ErrorAction SilentlyContinue |
                    Select-Object -First 5
            foreach ($h in $hits) {
                INFO ("{0}:{1}  {2}" -f $c.Name, $h.LineNumber, $h.Line.Trim())
            }
        }
    } else { WARN "설치 폴더에서 설정 파일(ini/xml/json)을 찾지 못했습니다." }

    # ProgramData 쪽 설정도 흔히 사용됨
    foreach ($alt in "$env:ProgramData\NX5", "$env:LOCALAPPDATA\NX5", "$env:APPDATA\NX5") {
        if (Test-Path $alt) { INFO "추가 설정 경로 발견: $alt" }
    }
}


# =====================================================================
Section "2-3. 카메라 / GPU / 시스템 리소스"
# =====================================================================

$cams = Get-PnpDevice -Class Camera,Image -ErrorAction SilentlyContinue | Where-Object Status -ne 'Unknown'
if ($cams) {
    foreach ($c in $cams) {
        if ($c.Status -eq 'OK') { OK "카메라: $($c.FriendlyName)" }
        else { NG "카메라 이상: $($c.FriendlyName) [$($c.Status)]" }
    }
} else { WARN "USB/UVC 카메라 장치가 감지되지 않았습니다. (GigE 카메라라면 정상일 수 있음)" }

if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) {
    $g = nvidia-smi --query-gpu=name,temperature.gpu,utilization.gpu,memory.used,memory.total `
                    --format=csv,noheader 2>$null
    if ($g) { OK "GPU: $g" }
} else { INFO "nvidia-smi 없음 (CPU 추론이거나 NVIDIA GPU 미장착)" }

$os  = Get-CimInstance Win32_OperatingSystem
$cpu = (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average
$memFreePct = [math]::Round($os.FreePhysicalMemory / $os.TotalVisibleMemorySize * 100, 1)
$upDays = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalDays, 1)

INFO "CPU 사용률 ${cpu}% / 여유 메모리 ${memFreePct}% / PC 가동 ${upDays}일"
if ($cpu -gt 90)       { WARN "CPU 사용률이 90%를 초과했습니다. 검사 주기 지연 우려." }
if ($memFreePct -lt 10){ WARN "여유 메모리가 10% 미만입니다." }

Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" | ForEach-Object {
    $freePct = [math]::Round($_.FreeSpace / $_.Size * 100, 1)
    if ($freePct -lt 10) { NG  "$($_.DeviceID) 여유 공간 ${freePct}% — 이미지 저장 실패 위험" }
    else                 { INFO "$($_.DeviceID) 여유 공간 ${freePct}% ($([math]::Round($_.FreeSpace/1GB,1)) GB)" }
}


# =====================================================================
Section "2-4. 최근 오류 로그"
# =====================================================================

$logDirs = @($AppPath, "$AppPath\log", "$AppPath\logs", "$env:ProgramData\NX5") |
           Where-Object { Test-Path $_ }
$found = $false
foreach ($d in $logDirs) {
    Get-ChildItem -Path $d -Include *.log,*.txt -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-1) } |
        Select-Object -First 5 | ForEach-Object {
            $found = $true
            $errs = Get-Content $_.FullName -Tail 500 -ErrorAction SilentlyContinue |
                    Select-String -Pattern 'error|fail|exception|timeout|오류|실패|예외' |
                    Select-Object -Last 5
            if ($errs) {
                WARN "$($_.Name) 최근 오류:"
                $errs | ForEach-Object { Write-Host "         $($_.Line.Trim())" -ForegroundColor DarkYellow }
            } else { OK "$($_.Name) — 최근 오류 없음" }
        }
}
if (-not $found) { INFO "최근 24시간 내 갱신된 로그 파일을 찾지 못했습니다." }

# 윈도우 이벤트 로그의 앱 크래시
$crash = Get-WinEvent -FilterHashtable @{LogName='Application'; Level=1,2; StartTime=(Get-Date).AddDays(-1)} `
                      -ErrorAction SilentlyContinue |
         Where-Object { $_.Message -match $ProcessPattern } | Select-Object -First 5
if ($crash) {
    foreach ($c in $crash) { NG "이벤트로그 오류 $($c.TimeCreated): $($c.Message.Split("`n")[0])" }
} else { OK "최근 24시간 내 NX5 관련 윈도우 이벤트 오류 없음" }


# =====================================================================
Section "점검 요약"
# =====================================================================
Write-Host ""
if ($script:Fail -gt 0) {
    Write-Host "  결과: 실패 $script:Fail 건 / 주의 $script:Warn 건 — 조치가 필요합니다." -ForegroundColor Red
} elseif ($script:Warn -gt 0) {
    Write-Host "  결과: 실패 0 건 / 주의 $script:Warn 건 — 동작하나 점검 권장." -ForegroundColor Yellow
} else {
    Write-Host "  결과: 모든 항목 정상." -ForegroundColor Green
}
Write-Host ""
exit $(if ($script:Fail -gt 0) { 1 } else { 0 })
