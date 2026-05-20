# Hardware Monitor

macOS 메뉴바에서 CPU, GPU, RAM, 온도를 실시간으로 모니터링하는 경량 앱입니다.

---

## 설치

### 요구사항

- macOS (Apple Silicon)
- Xcode Command Line Tools

```bash
xcode-select --install
```

### 설치 방법

저장소를 클론한 뒤 `install.sh`를 실행합니다.

```bash
git clone https://github.com/minsangKang/Hardware-Monitor.git
cd Hardware-Monitor
chmod +x install.sh
./install.sh
```

스크립트가 자동으로 아래 작업을 수행합니다.

1. Swift로 릴리즈 빌드
2. `.app` 번들 생성
3. `~/Applications`에 설치
4. LaunchAgent 등록 (로그인 시 자동 실행)

설치가 완료되면 메뉴바에 앱이 바로 실행됩니다.

---

## 제거 및 종료

### 앱 종료 (재시작 전까지만)

```bash
launchctl unload ~/Library/LaunchAgents/com.devminsang.hardwaremonitor.plist
```

### 완전 제거

```bash
launchctl unload ~/Library/LaunchAgents/com.devminsang.hardwaremonitor.plist
rm -rf ~/Applications/HardwareMonitor.app
rm ~/Library/LaunchAgents/com.devminsang.hardwaremonitor.plist
```

---

## 기능

### 메뉴바 HUD

메뉴바에 4개의 컬러 점으로 현재 상태를 표시합니다.

```
● ●   (좌상: CPU  / 우상: GPU)
● ●   (좌하: RAM  / 우하: 온도)
```

색상은 부하 수준에 따라 변합니다.

| 색상 | CPU / GPU / RAM | 온도 |
|------|----------------|------|
| 초록 | 0 ~ 49% | ~ 49°C |
| 노랑 | 50 ~ 74% | 50 ~ 59°C |
| 주황 | 75 ~ 89% | 60 ~ 64°C |
| 빨강 | 90% 이상 | 65°C 이상 |

### 대시보드

메뉴바 아이콘을 클릭하면 상세 대시보드 창이 열립니다.

- **CPU**: 전체 코어 사용률 (%)
- **GPU**: GPU 코어 사용률 (%)
- **RAM**: 실제 사용 메모리 비율 (Activity Monitor 기준)
- **TEMP**: CPU / GPU 최고 온도 (°C)

각 패널은 원형 게이지와 최근 60초 히스토리 바 차트로 구성되며, 1초마다 업데이트됩니다.

---

## 스크린샷

<table>
  <tr>
    <th align="center">CPU 집중 작업</th>
    <th align="center">GPU 집중 작업</th>
  </tr>
  <tr>
    <td align="center"><img src="screenshots/cpu-intensive.png" width="420"/></td>
    <td align="center"><img src="screenshots/gpu-intensive.png" width="420"/></td>
  </tr>
  <tr>
    <td>
      CPU 사용률이 77%로 높아 주황색으로 표시되고, 온도가 77°C까지 상승해 빨간색 경고 상태입니다. GPU는 유휴 상태(0%), RAM은 24%로 여유 있습니다. 히스토리 차트에서 CPU 부하가 점진적으로 증가한 과정을 확인할 수 있습니다.
    </td>
    <td>
      GPU 사용률이 51%로 노란색 단계에 진입했고, GPU 부하에 따라 RAM도 97%까지 상승해 빨간색 경고 상태입니다. CPU는 27%로 안정적이며, 온도는 62°C로 주황색입니다. 히스토리 차트에서 GPU 부하가 급격히 오른 시점을 확인할 수 있습니다.
    </td>
  </tr>
</table>
