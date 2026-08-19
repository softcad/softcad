# NX5 UV Vision Inspection / ADAM I/O 현장 점검 스크립트

미니 PC에서 실행 중인 `C:\Program Files\NX5 UV Vision Inspection` 과
ADAM I/O 모듈(Modbus TCP)의 상태를 한 번에 점검합니다.

> **중요**: 이 스크립트는 반드시 **점검 대상 미니 PC에서 직접** 실행해야 합니다.
> 원격/클라우드 환경에서는 공장 내부 LAN의 ADAM 모듈에 도달할 수 없습니다.

## 실행 방법

미니 PC에서 PowerShell을 **관리자 권한으로 실행** 후:

```powershell
# 1) 점검만 (아무것도 변경하지 않음) — 먼저 이것부터 실행하십시오
powershell -ExecutionPolicy Bypass -File .\Check-AiVision.ps1 -AdamIp <ADAM_IP>

# 2) PC의 NIC IP를 ADAM 대역으로 설정한 뒤 점검 (네트워크 설정을 변경함)
powershell -ExecutionPolicy Bypass -File .\Check-AiVision.ps1 `
    -AdamIp 192.168.1.50 `
    -SetLocalIp -LocalIp 192.168.1.10 -Prefix 24 -InterfaceAlias 'Ethernet'
```

`-SetLocalIp` 는 지정한 NIC의 기존 IPv4 주소를 제거하고 새로 할당합니다.
해당 NIC로 원격 접속 중이라면 연결이 끊어지므로 **콘솔에서 직접** 실행하십시오.

## 파라미터

| 파라미터 | 기본값 | 설명 |
|---|---|---|
| `-AdamIp` | `10.0.0.1` | ADAM 모듈 IP (Advantech ADAM-6000 시리즈 공장 초기값) |
| `-ModbusPort` | `502` | Modbus TCP 포트 |
| `-UnitId` | `1` | Modbus Unit ID (Slave ID) |
| `-AppPath` | `C:\Program Files\NX5 UV Vision Inspection` | NX5 설치 경로 |
| `-ProcessPattern` | `NX5\|Vision\|Inspection` | 프로세스 이름 매칭 정규식 |
| `-SetLocalIp` | (꺼짐) | PC NIC IP 변경 활성화 스위치 |
| `-LocalIp` / `-Prefix` / `-InterfaceAlias` | — | 변경할 IP / 프리픽스 / NIC 이름 |

NIC 이름은 `Get-NetAdapter` 로 확인할 수 있습니다.

## 점검 항목

**1단계 — ADAM IP 및 환경 설정**

| 항목 | 내용 |
|---|---|
| 1-1 | 미니 PC의 NIC 목록, IP/프리픽스, 링크 상태, 링크 속도 |
| 1-2 | ADAM IP와 동일 서브넷 여부 판정 (필요 시 IP 설정) |
| 1-3 | Ping 4회 (응답률·평균 RTT), ARP MAC 조회 및 Advantech OUI(`00-D0-C9`) 대조 |
| 1-4 | Modbus TCP 포트 연결 → **실제 FC 0x01 Read Coils 요청/응답**, 웹 설정 페이지(80/443) |

**2단계 — NX5 앱 상태**

| 항목 | 내용 |
|---|---|
| 2-1 | 설치 경로·실행파일, 프로세스 가동 여부, 메모리/스레드/가동시간, 응답성, **앱→ADAM TCP 세션 유지 여부** |
| 2-2 | 설정 파일(ini/xml/json/cfg)에 기록된 IP 주소 추출 |
| 2-3 | 카메라 장치 상태, GPU(nvidia-smi), CPU·메모리·디스크 여유 |
| 2-4 | 최근 24시간 로그의 오류 라인, 윈도우 이벤트 로그의 앱 크래시 |

## 판정 기준

| 표시 | 의미 |
|---|---|
| `[정상]` | 이상 없음 |
| `[주의]` | 동작하지만 점검 권장 (패킷 손실, RTT>10ms, 메모리>4GB, CPU>90%, 가동시간<5분 등) |
| `[실패]` | 조치 필요 |

종료 코드: `[실패]` 가 1건 이상이면 `1`, 아니면 `0` → 배치/스케줄러 연동 가능.

## 검증 상태

배포 전 다음을 검증했습니다.

- PowerShell AST 파서 구문 검증 통과 (파싱 오류 0건)
- 서브넷 판정 로직 단위 테스트 6/6 통과 (/24, /25, /16 경계 포함)
- Modbus TCP ADU 구성 검증 (Length 필드 = 실제 PDU 길이 일치)
- Mock ADAM 서버 대상 종단 통신 테스트 통과
  - 정상 응답 → Coil 비트 디코딩 일치 (`00001010`)
  - 예외 응답(FC `0x83`) 정상 감지
  - 닫힌 포트 → 타임아웃 정상 처리

단, **Windows 전용 cmdlet**(`Get-NetIPAddress`, `Get-PnpDevice`, `Get-WinEvent` 등)이
포함된 구간은 실제 Windows 미니 PC에서의 첫 실행으로 확인이 필요합니다.
