# CokacRecorder

> 이전 이름: QuickRecord (PRD의 가칭). 소스 폴더·모듈 이름(`Sources/QuickRecord`, `QuickRecordCore`)은 내부 이름이라 그대로 둡니다.

메뉴바에 상주하면서 전역 단축키 한 번으로 화면 녹화를 시작하고, 같은 단축키로 끝내면 MP4 파일을 클립보드에 **파일 객체**로 복사하는 macOS 앱입니다. 요구사항은 `../QuickRecord_PRD.md`(v1.0)를 따릅니다.

> **현재 상태: P0 구현 초안. macOS 빌드 성공, 실제 동작은 미검증**
> macOS(Xcode, macOS SDK 27.2)에서 앱 타깃을 포함한 전체 빌드에 성공했고 자동 테스트 63개가 통과했습니다. 녹화, 단축키, 붙여넣기 같은 실제 동작은 아직 실행해 보지 않았습니다. 아래 ‘검증 현황’을 참고하세요.

## 구조

```text
QuickRecord/
├── Package.swift                 # SwiftPM: QuickRecordCore(+테스트), macOS에서는 CokacRecorder 앱 타깃 추가
├── project.yml                   # XcodeGen 스펙 → CokacRecorder.xcodeproj
├── scripts/
│   ├── build-app.sh              # SwiftPM으로 CokacRecorder.app 생성 및 서명
│   ├── make-dmg.sh               # Developer ID 서명, DMG, 공증, 다운로드 페이지 반영, 배포 커밋
│   └── signing.env.example       # 로컬 서명 설정 예시 (signing.env는 git 제외)
├── Sources/
│   ├── QuickRecordCore/          # Foundation만 사용 (macOS·Linux에서 빌드/테스트)
│   │   ├── Models/               # RecordingState, RecordingItem, AppSettings, KeyCombo
│   │   ├── Recording/            # RecordingCoordinator(상태 머신), 서비스 프로토콜, 오류
│   │   ├── Policies/             # 단축키 중복 차단, 출력 해상도, 모니터 선택, 파일명, 보존 정책
│   │   └── Storage/              # RecordingStore(파일 이동·기록·정리)
│   └── QuickRecord/              # macOS 앱
│       ├── App/                  # main, AppDelegate, 메뉴바(StatusItemController)
│       ├── Services/             # ScreenRecording, Hotkey, Permission, Clipboard, Feedback, SystemEvent
│       ├── Features/             # 설정(일반/단축키/녹화/저장소), 온보딩
│       └── Resources/            # Info.plist(LSUIElement), entitlements
└── Tests/QuickRecordCoreTests/   # 코어 테스트
```

PRD 6.2의 서비스 구성을 따르되, 테스트할 수 있는 로직은 모두 `QuickRecordCore`로 옮겼습니다. 코디네이터는 `ScreenRecording`, `VideoValidating`, `ClipboardWriting` 등의 프로토콜에만 의존하므로, 테스트에서는 가짜 구현을 주입하고 앱에서는 실제 구현을 주입합니다.

## 요구 사항

- macOS 15 이상 (`SCRecordingOutput` 사용)
- Xcode 16 이상 (macOS 15 SDK, Swift 6 툴체인)
- 선택: [XcodeGen](https://github.com/yonaskolb/XcodeGen) (Xcode 프로젝트로 작업할 때)

## 빌드 및 실행

> 쉬운 순서만 필요하면 [`BUILD_AND_RELEASE.txt`](BUILD_AND_RELEASE.txt)를 보세요. 개발 중 빌드, 버전 올리기, DMG 만들기, 문제 해결이 한 파일에 있습니다.

### 방법 A: 스크립트 (Xcode 프로젝트 없이)

```bash
cd CokacRecorder
swift test                                  # 코어 테스트
scripts/build-app.sh                        # build/CokacRecorder.app (ad-hoc 서명)
open build/CokacRecorder.app
```

앱은 반드시 `open`(또는 Finder)으로 실행하세요. `build/CokacRecorder.app/Contents/MacOS/CokacRecorder`를 터미널에서 직접 실행하면, macOS가 화면 녹화 권한을 CokacRecorder가 아니라 터미널 앱(iTerm, Terminal) 기준으로 확인합니다. 그러면 권한 목록에 CokacRecorder가 나타나지 않습니다.

개발 중에는 고정된 서명을 쓰는 것이 좋습니다. 화면 녹화 권한은 코드 서명에 묶이는데, ad-hoc 서명은 빌드할 때마다 바뀌어서 권한을 매번 다시 요청합니다. 인증서 이름은 git이 무시하는 `scripts/signing.env`에서 스크립트들이 읽습니다. 이 파일은 `scripts/make-dmg.sh`를 처음 실행할 때 키체인에서 찾은 값으로 자동으로 만들어지며, 직접 만들어도 됩니다(`scripts/signing.env.example` 참고, 인증서 만드는 방법은 `BUILD_AND_RELEASE.txt` 0번).

```bash
scripts/run.sh      # 종료 → 빌드 → 앱 등록 → (ad-hoc이면 권한 초기화) → 실행
```

인증서로 서명하면 다시 빌드해도 권한이 유지됩니다. 시스템 설정에는 허용으로 보이는데 앱이 권한이 없다고 하면, 그 허용은 서명이 다른 이전 빌드에 묶여 있는 것입니다. 이럴 때는 `KEEP_PERMISSION=0 scripts/run.sh`로 권한을 초기화한 뒤 메뉴 "녹화 시작" → "Open System Settings" → CokacRecorder 켜기 → "Quit & Reopen" 순서로 다시 허용하세요.

### 방법 B: Xcode

```bash
brew install xcodegen
cd CokacRecorder && xcodegen generate
open CokacRecorder.xcodeproj                  # Signing & Capabilities에서 Team 지정 후 Run
```

`Package.swift`를 Xcode로 직접 열면 코어 테스트(⌘U)를 실행할 수 있습니다. 다만 그렇게 실행한 앱 타깃은 .app 번들이 아니어서(Info.plist 없음) 알림이 꺼지고 Dock 아이콘 처리가 달라집니다. 앱을 실행할 때는 A나 B를 사용하세요.

### 배포 (PRD 11 4단계)

```bash
scripts/make-dmg.sh
```

서명과 공증 준비는 `scripts/ensure-signing.sh`가 알아서 합니다. 키체인에서 Developer ID Application 인증서를 찾고, 공증 프로필 `cokacrecorder-notary`가 없으면 처음 한 번 Apple ID와 앱 암호를 물어 저장합니다. 찾은 값은 `scripts/signing.env`에 적어 둡니다.

유니버설 바이너리(arm64 + x86_64)로 빌드하고 Hardened Runtime을 켠 뒤 DMG로 묶어 공증합니다. 번들 ID `com.cokac.CokacRecorder`는 임시값이므로 `Info.plist`와 `project.yml`에서 함께 바꾸세요.

## 다운로드 페이지 (GitHub Pages)

https://kstost.github.io/CokacRecorder/ — 저장소 최상위의 `index.html`(한 파일, 외부 리소스 없음, 한국어·영어·일본어·중국어 자동 선택), `assets/`, `downloads/`가 다운로드 페이지입니다. GitHub Pages가 `main` 브랜치의 최상위를 서비스하고, `.nojekyll`이 README 자동 변환을 끕니다. 배포할 DMG는 버전 없는 이름 `downloads/CokacRecorder.dmg`로 두고, 버전·크기·SHA-256은 `downloads/release.json`에 있어 페이지가 읽어 표시합니다. 둘 다 `scripts/make-dmg.sh`가 쓰고 `Release <버전> (build <빌드>)`로 커밋까지 하므로, 배포할 때 `index.html`은 고치지 않고 `git push`만 하면 됩니다(`BUILD_AND_RELEASE.txt` 2-(5), 2-(6)).

## 언어

UI는 한국어, 영어, 일본어, 중국어(간체)로 표시됩니다. 앱이 시작될 때 macOS의 선호 언어 목록(시스템 설정 › 일반 › 언어 및 지역, 앱별 언어 포함)에서 지원하는 첫 언어를 고르고, 없으면 영어를 씁니다. 문구는 `L(ko:en:ja:zh:)`로 코드 안에 언어별로 함께 적혀 있습니다(`Sources/QuickRecordCore/Models/Localization.swift`).

## 앱 아이콘

`Sources/QuickRecord/Resources/AppIcon/AppIcon-1024.png`는 사용자의 요청으로 codex의 이미지 생성 기능으로 만든 이미지를, 바깥 노이즈를 지우고 macOS 아이콘 규격(1024 px 캔버스, 824 px 라운드 사각형)에 맞춘 것입니다. `scripts/build-app.sh`가 빌드할 때 `sips`·`iconutil`로 `AppIcon.icns`를 만들어 넣습니다. Xcode 프로젝트(project.yml)에는 아이콘이 아직 연결되어 있지 않습니다.

## 권한

| 권한 | 필요 여부 | 비고 |
|---|---|---|
| 화면 및 시스템 오디오 녹음 | 필요 | 온보딩 또는 첫 녹화 때 안내. 허용 후 앱을 다시 시작해야 반영될 수 있음(온보딩에 ‘다시 시작’ 버튼) |
| 손쉬운 사용 / 입력 모니터링 | 불필요 | Carbon `RegisterEventHotKey`는 이 권한 없이 동작 |
| 알림 | 선택 | 완료 알림을 켰을 때만 요청 |
| 마이크 | 선택 | 설정 › 녹화 › "마이크 녹음"을 켤 때만 요청(기본 꺼짐). Hardened Runtime용 `com.apple.security.device.audio-input` entitlement 포함 |

권한이 없는 상태에서 단축키를 누르면 녹화를 시작하지 않고, 권한 안내 창을 띄웁니다. 이 창은 포커스를 가져갑니다.

## 저장 경로

```text
~/Library/Application Support/CokacRecorder/
├── Recordings/     # 검증을 마친 MP4 (클립보드에는 이 경로가 복사됨)
├── InProgress/     # 녹화 중인 파일. 검증에 성공해야 Recordings/로 이동
└── history.json    # 최근 녹화 메타데이터 (경로가 아닌 파일명 저장)
```

파일명은 `CokacRecorder_2026-12-15_10-38-21_A1B2.mp4` 형식입니다. 메뉴의 ‘녹화 폴더 열기’와 설정 › 저장소에서 폴더를 열 수 있습니다.

설정 › 저장소 › 저장 위치 › ‘변경…’으로 완성된 MP4를 저장할 폴더를 직접 고를 수 있습니다.
- 고른 폴더에는 파일이 하위 폴더 없이 바로 저장됩니다. 녹화 중인 파일(`InProgress/`)과 기록은 계속 Application Support에 둡니다. 고른 폴더의 기록은 폴더마다 `History/<경로 해시>.json`에 따로 저장해서, 폴더를 다시 고르면 고정 표시와 길이 정보가 돌아옵니다.
- 고른 폴더에서는 `CokacRecorder_`로 시작하는 MP4만 녹화로 다룹니다. 그래서 자동 정리가 사용자의 다른 파일을 지우지 않습니다.
- 폴더를 바꿔도 이전 녹화는 옮기지 않고 원래 폴더에 남습니다. 녹화 중이거나 저장 중에는 바꿀 수 없습니다.
- 시작할 때 고른 폴더가 없으면(외장 드라이브 분리 등) 기본 폴더에 저장하고 설정에 경고를 띄웁니다. 녹화 중에 폴더가 사라지면 파일을 `InProgress/`에 남겨 다음 실행 때 복구합니다. 고른 폴더는 앱이 새로 만들지 않습니다.
- 디스크 여유 공간은 Application Support 쪽과 고른 폴더 쪽 중 작은 값으로 확인합니다.

## 동작 요약

1. 단축키(기본 `⌃⌥⌘R`)를 누르면 권한, 보존 한도, 디스크 여유 공간(설정한 한계 + 1.2 GB, 기본 1.5 GB)을 확인합니다.
2. 커서가 있는 모니터를 고르고 종료할 때까지 고정합니다. 커서가 화면 밖에 있으면 가장 가까운 모니터, 그다음 주 모니터 순으로 대신 고릅니다.
3. `SCRecordingOutput`으로 MP4를 녹화합니다. 코덱은 기본 H.264(설정에서 HEVC 선택 가능)이고, HEVC를 지원하지 않는 Mac에서는 HEVC를 골라도 H.264로 녹화합니다. `SCRecordingOutput`은 코덱과 파일 형식만 받고 비트레이트는 macOS가 정합니다. 녹화 상태로 바꾸는 시점은 `recordingOutputDidStartRecording` 콜백을 받은 뒤입니다.
4. 다시 누르면 `stopCapture()`를 호출하고 `recordingOutputDidFinishRecording` 콜백을 기다립니다(제한 20초).
5. 파일 크기가 0보다 큰지, `AVURLAsset`으로 재생 가능하고 비디오 트랙이 있으며 길이가 0보다 큰지 검증합니다. 통과하면 `Recordings/`로 옮기고 `NSPasteboard`에 `NSURL`을 씁니다.
6. 메뉴바에 체크 표시를 2초 동안 띄우고, 설정에 따라 효과음과 알림을 냅니다.

어느 단계에서든 실패하면 클립보드를 바꾸지 않고 경고 아이콘과 원인을 보여 줍니다. 원인은 메뉴 상단에 다음 녹화를 시작할 때까지 남아 있습니다.

| 상황 | 동작 |
|---|---|
| 준비·저장 중 단축키 입력 | 무시하고 경고음. 키 자동 반복과 0.4초 안의 연속 입력도 무시 |
| 녹화 중 디스크 여유 공간이 설정한 한계(설정 › 저장소, 100 MB–100 GB, 기본 300 MB) 미만 | 자동 종료 후 유효한 파일만 복사. 남은 공간·한계·디스크·저장 결과를 담은 창을 띄움 |
| 잠자기, 화면 잠금, 사용자 전환 | 종료하고 유효한 파일 마무리. 자동으로 재개하지 않음 |
| 녹화 중인 모니터 분리 | 종료하고 유효한 파일만 복사, 알림에 사유 표시 |
| 녹화 중 앱 종료 | ‘저장 후 종료 / 취소’ 확인 창 |
| 강제 종료 후 다음 실행 | `InProgress/`의 파일을 검증해 유효하면 ‘복구됨’으로 추가(복사하지 않음), 아니면 삭제 |
| 클립보드 복사 실패 | 파일은 남기고 메뉴의 ‘마지막 영상 다시 복사’ 제공 |
| 복사하려는 파일이 삭제됨 | 안내 후 목록 갱신, 클립보드는 그대로 둠 |

**보존 정책:** 7일이 지난 영상을 지운 뒤, 합계가 5 GB 미만이 될 때까지 오래된 영상부터 지웁니다. 고정한 영상, 지금 클립보드에 있는 영상, 1시간 안에 복사한 영상은 지우지 않습니다. 클립보드를 읽을 수 없을 때는 마지막으로 복사한 영상을 지우지 않습니다. 보호 대상만으로 한도를 넘으면 새 녹화를 거절합니다.

## PRD에서 구체화하거나 해석한 부분

- **해상도 기본값:** ‘1920×1080 이내’입니다. 원본 비율을 유지하고 업스케일하지 않으며 짝수 픽셀로 맞춥니다. 세로 모니터에는 1080×1920 상자를 적용합니다. ‘원본’은 코덱 한계 안으로 줄입니다(H.264 4096×2304, HEVC 8192×4320).
- **코덱 기본값:** H.264입니다(PRD 5.2). 용량을 줄이려고 한때 HEVC를 기본으로 했지만, 실제로는 HEVC 파일이 더 커서 H.264로 되돌렸습니다(2026-12-15 결정). 비트레이트는 macOS가 정하기 때문입니다. HEVC가 기본이던 때 저장된 설정은 이어받지 않습니다(`videoCodecV2` 키). HEVC는 4096×2304보다 큰 원본 해상도를 그대로 녹화할 때 고릅니다.
- **`failed` 상태:** 실패하면 `failed`로 바뀌고 5초 뒤 `idle`로 돌아갑니다. `failed` 상태에서도 단축키로 바로 새 녹화를 시작할 수 있습니다.
- **단축키 충돌 감지:** `kEventHotKeyExclusive` 옵션으로 등록해, 다른 앱이 이미 쓰는 조합이면 실패하도록 했습니다. 새 키 등록에 실패하면 기존 키를 다시 등록합니다. ⌘ 또는 ⌃를 반드시 포함해야 하고(F1–F20은 단독 허용), macOS 예약 단축키는 거부합니다.
- **녹화에서 제외하는 창:** 앱 자신의 창(설정·온보딩)은 녹화에서 뺍니다. 메뉴바 아이콘도 앱 소유라 영상에 나오지 않습니다.
- **자동 정리 보호 시간:** ‘즉시 삭제하지 않는다’를 ‘복사 후 1시간 보호’로 정했습니다.
- **알림 문구와 UI:** 한국어로만 작성했습니다(지역화 파일 없음).

## 검증 현황

### 실행한 것

- macOS(Apple Silicon, Xcode, macOS SDK 27.2) `swift test`: 앱 타깃 포함 빌드 성공, 63개 테스트 통과 (2026-12-15)
- Linux(Swift 6.4.3) `swift test`: 63개 테스트 통과. 직렬 3회, 병렬 1회 실행해 모두 실패 없음.
  - 상태 머신: 정상 흐름 순서(preparing → recording → finalizing → idle), 준비·저장 중 입력 무시, 시작·마무리 타임아웃, 늦게 끝난 시작 취소, 이전 세션의 중단 콜백 무시
  - 실패 경로: 권한 없음, 검증 실패, 0바이트 파일, 출력 실패, 디스크 부족, 저장 한도 초과. 모두 클립보드를 건드리지 않음
  - 중단 처리: 모니터 분리, 잠금, 최대 시간, 녹화 중 디스크 부족
  - 클립보드: 자동 복사 끔, 복사 실패 후 재복사, 삭제된 파일 재복사
  - 보존: 기간과 용량 정리, 고정·클립보드 보호, 보호 해제 뒤 정리
  - 기타: 50회 반복 녹화(동시 세션 최대 1개, 파일명 중복 0), 앱 종료 시 저장, 강제 종료 복구
  - 정책: 단축키 게이트, 키 조합 검증, 해상도 계산(Retina, 울트라와이드, 세로, 5K, 비율 유지), 모니터 선택(경계, 음수 좌표, 화면 밖), 파일명, 설정 기본값과 보정, 저장소

### 실행하지 못한 것: 미검증 (macOS 실기 필요)

| 항목 | 상태 |
|---|---|
| `scripts/build-app.sh`로 .app 생성 및 실행 | **미검증** |
| ScreenCaptureKit 녹화 → MP4 생성 → QuickTime 재생 | **미검증** |
| 전역 단축키(다른 앱 사용 중, 포커스 유지) | **미검증** |
| Finder에서 ⌘V로 MP4 붙여넣기 | **미검증** |
| Retina, 외부, 세로 모니터, 모니터 분리 | **미검증** |
| 잠자기·잠금·권한 철회 시 동작 | **미검증** |
| PRD 9 성능 목표(150ms 피드백, 1초 시작, 2초 복사, 대기 CPU·메모리) | **미측정** |
| Developer ID 서명, 공증, DMG 생성 | 확인 (2026-12-15, `scripts/make-dmg.sh`: 공증 Accepted, staple 성공, `source=Notarized Developer ID`) |
| 다른 Mac에서 DMG 설치·실행 | **미검증** |

### 대상 앱 붙여넣기 호환성 (PRD 10.1)

CokacRecorder가 하는 일은 파일 URL을 클립보드에 넣는 것까지입니다. 대상 앱이 그 파일을 첨부로 받는지, 영상 내용을 분석하는지는 별개 문제이며 아직 확인하지 않았습니다.

| 대상 앱 | 버전 | ⌘V 첨부 | 대체 방법 | 확인일 |
|---|---|---|---|---|
| Finder | | 미검증 | – | |
| Codex Desktop | | 미검증 | 드래그 / 파일 첨부 | |
| ChatGPT (macOS 앱) | | 미검증 | 드래그 / 파일 첨부 | |
| ChatGPT (웹, Safari/Chrome) | | 미검증 | 드래그 / 파일 첨부 | |
| Slack / 메신저 | | 미검증 | 드래그 / 파일 첨부 | |

## macOS에서 처음 확인할 것 (기술 검증 단계)

1. `scripts/build-app.sh` → `open build/CokacRecorder.app`
2. 첫 실행: 온보딩 → 권한 허용 → 다시 시작
3. 다른 앱에서 `⌃⌥⌘R` 두 번 → 알림 → Finder 빈 창에서 ⌘V → QuickTime 재생
4. 위 호환성 표를 실제 버전으로 채우기
5. 녹화 중 화면 잠금과 외부 모니터 분리 시험
6. Console.app에서 `subsystem:com.cokac.CokacRecorder` 로그 확인

## 알려진 제약과 주의

- **녹화 권한 재확인:** macOS 15는 화면 녹화 앱에 허용을 주기적으로 다시 묻습니다. 단축키를 누른 순간 이 창이 뜨면 시작이 10초 제한에 걸려 실패할 수 있습니다. 허용한 뒤 다시 누르면 됩니다.
- **소리:** 시스템 소리는 기본으로 녹음합니다(추가 권한 없음). 마이크는 설정에서 켤 때만 녹음합니다. CokacRecorder 자신의 효과음은 녹음하지 않습니다. 둘 다 MP4 안에 AAC로 들어갑니다.
- **녹화 대상:** 창 녹화와 영역 녹화는 지원하지 않습니다(P1).
- **로그인 시 실행:** 설정 › 일반 › "로그인 시 자동 실행"(기본 꺼짐, `SMAppService.mainApp`). 등록된 앱 경로가 실행되므로 `/Applications`에 설치한 앱에서 켜는 것이 좋습니다.
- **저장 위치:** 사용자가 바꿀 수 없습니다(후속 기능).
- **녹화 중 화면 표시:** 녹화 중에는 macOS 자체 표시(메뉴바의 보라색 아이콘)와 CokacRecorder의 빨간 아이콘이 함께 나타나며, 둘 다 숨길 수 없습니다.
- **로그:** 파일 경로와 영상 내용은 기록하지 않습니다. 오류 메시지는 public으로 남깁니다.
