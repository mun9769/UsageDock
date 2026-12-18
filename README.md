# Usage Dock

**Claude Code와 Codex에 로그인하면 남은 사용량이 바로 연결됩니다.** Windows에서는 알림 영역에, macOS에서는 메뉴 막대에 두고 아이콘에 마우스만 올려 보세요. 작업 중에도 계속 보고 싶으면 위젯을 화면 위에 고정할 수 있습니다.

[![Windows용 ZIP 다운로드](https://img.shields.io/badge/Windows-ZIP%20%EB%8B%A4%EC%9A%B4%EB%A1%9C%EB%93%9C-0078D4?style=for-the-badge&logo=windows&logoColor=white)](https://github.com/mun9769/UsageDock/raw/refs/heads/main/UsageDock-Windows.zip)
[![macOS용 ZIP 다운로드](https://img.shields.io/badge/macOS-ZIP%20%EB%8B%A4%EC%9A%B4%EB%A1%9C%EB%93%9C-1D1D1F?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/mun9769/UsageDock/raw/refs/heads/main/UsageDock-macOS.zip)

## 주요 기능

- **남은 한도 한눈에 보기**: Claude와 Codex의 5시간 한도·주간 한도가 몇 % 남았는지, 언제 초기화되는지 보여 줍니다.
- **Claude Fable 사용량**: Claude의 Fable 모델 주간 한도도 함께 보여 줍니다. 우클릭 메뉴에서 켜고 끌 수 있고, 켜도 위젯 높이는 그대로입니다.
- **아이콘에 마우스 올려 확인**: 작업표시줄(macOS는 메뉴 막대) 아이콘에 포인터를 올리면 요약 창이 뜹니다.
- **화면 위에 고정(◆)**: 위젯을 다른 창 위에 띄워 둡니다.
- **창 위치 옮기기(✥)**: 위젯을 원하는 곳으로 끌어 옮기고 그 자리에 고정합니다. 위치는 다음 실행 때도 유지됩니다.
- **요약 막대(▬)**: 작업표시줄 바로 위(macOS는 메뉴 막대)에 두 서비스의 잔여량을 한 줄로 표시합니다.
- **표시할 서비스 선택**: 우클릭 메뉴에서 Codex·Claude·Claude Fable 사용량을 켜고 끕니다.
- **5시간 초기화 자동 메시지**: 5시간 한도가 초기화될 때 해당 서비스에 짧은 확인 메시지를 자동으로 한 번 보냅니다.

## Windows에 설치하고 로그인하기

1. 위 **Windows** 버튼으로 ZIP을 받고, 파일을 우클릭해 **모두 압축 풀기**를 선택합니다.
2. 압축을 푼 폴더에서 **Install.cmd**를 두 번 클릭합니다. 위젯이 열리고 바탕 화면에 **Usage Dock** 바로가기가 생깁니다. 다음 Windows 로그인 때도 자동으로 시작합니다.
3. 사용하는 서비스의 CLI를 설치한 뒤 위젯에서 **로그인**을 누릅니다. 브라우저에서 로그인 절차를 마치면 사용량이 표시됩니다. CLI에 이미 로그인했다면 기존 로그인을 사용합니다. 갱신하려면 **↻**를 누르세요.

사용할 서비스만 설치하면 됩니다. [Claude Code 설치 안내](https://code.claude.com/docs/en/setup) · [Codex CLI 설치 안내](https://developers.openai.com/codex/cli/)

## macOS에 설치하기

터미널에 아래 한 줄을 붙여 넣으면 최신 버전을 받아 `~/Applications`에 설치하고 바로 실행합니다. 다음 로그인 때도 자동으로 시작합니다.

```bash
curl -fsSL https://raw.githubusercontent.com/mun9769/UsageDock/main/mac/install.sh | bash
```

위 **macOS** 버튼으로 ZIP을 직접 받아도 됩니다. 압축을 풀어 나온 **UsageDock.app**을 응용 프로그램 폴더로 옮기고 실행하세요. Apple 공증을 받지 않은 앱이라 처음에는 “확인되지 않은 개발자” 경고가 뜹니다. **시스템 설정 → 개인정보 보호 및 보안**에서 **그래도 열기**를 누르면 됩니다. 터미널 한 줄 설치는 이 경고가 뜨지 않습니다.

<img src="docs/mac-widget.png" alt="macOS 메뉴 막대의 Usage Dock 요약과 그 아래에 고정된 위젯. Claude 카드에 Fable 줄이 있다" width="600">

- 메뉴 막대 오른쪽의 **초록·주황 막대 아이콘**이 Usage Dock입니다. 아이콘 옆 `Claude 63%/81% Fable 59%`는 **5시간/주간** 남은 한도와 **Fable 주간** 남은 한도입니다. 위젯의 **▬**로 이 글자를 숨기고 아이콘만 둘 수 있습니다.
- 아이콘을 클릭하면 위젯을 열고 닫습니다. 우클릭하면 서비스 선택과 종료 메뉴가 나옵니다.
- 위젯은 처음에 메뉴 막대 아래 오른쪽에 열립니다. 버튼과 우클릭 메뉴는 Windows와 같습니다.
- **로그인**을 누르면 터미널 창이 열리고 해당 CLI의 로그인 명령이 실행됩니다.
- Claude Code는 macOS에서 로그인 정보를 키체인에 저장합니다. 키체인 접근을 묻는 창이 뜨면 **항상 허용**을 누르세요.
- 새로고침 단축키는 **⌃⌥⇧Q**(Control+Option+Shift+Q)입니다.

<img src="docs/mac-menubar-hover.png" alt="macOS 메뉴 막대 아이콘에 마우스를 올렸을 때 열리는 Claude와 Codex 한도 요약. 오른쪽 열이 Fable이다" width="600">

아이콘에 포인터를 올리면 위 사진처럼 요약 창이 뜹니다. macOS 사진은 GitHub Actions의 macOS 가상 머신에서 앱을 예시 값으로 실행해 화면 전체를 캡처한 것입니다.

## 화면 위에 고정하기

<img src="docs/win-widget.png" alt="Windows 바탕 화면 오른쪽 아래, 작업표시줄 위에 고정된 Claude와 Codex 한도 위젯. Claude 카드에 5시간, 주간, Fable 줄이 있다" width="440">

상단 **◆**는 다른 창 위에 고정된 상태입니다. 누르면 **◇**로 바뀌고 고정이 풀립니다. **×**를 누르면 트레이로 숨깁니다. 위젯 아래 검은 막대는 **▬**로 켜고 끄는 요약 막대입니다. 사진 속 백분율은 캡처 당시 남은 한도입니다.

## Claude Fable 사용량 보기

Claude 카드의 세 번째 줄 **Fable**은 Fable 모델의 **주간** 남은 한도와 초기화까지 남은 시간입니다. 일반 주간 한도와 별도로 계산되므로 Fable을 많이 쓰면 이 값이 먼저 줄어듭니다. Fable 줄을 켜면 위젯 높이를 늘리지 않도록 갱신 시각이 Claude 제목 오른쪽으로 옮겨 갑니다. 요약 막대와 아이콘 위 요약 창에도 Fable 값이 함께 표시됩니다.

Fable 줄을 끄려면 위젯을 우클릭해 **Claude Fable 사용량**의 체크를 해제하세요. 끄면 예전처럼 5시간·주간 한도만 보입니다. 사용 중인 계정에 Fable 한도가 없으면 값 자리에 **—**가 표시됩니다.

## 창 위치 옮기고 고정하기(✥)

<img src="docs/win-move.png" alt="위젯 상단 × 바로 왼쪽의 이동 버튼을 빨간 테두리로 강조한 화면. 이동 모드라 버튼이 초록색이다" width="440">

상단 **× 바로 왼쪽**의 **✥** 버튼(사진의 빨간 테두리)을 누르면 버튼이 초록색으로 바뀌고, 위젯의 빈 곳을 마우스로 끌어 원하는 자리로 옮길 수 있습니다. **✥**를 다시 누르면 그 자리에 고정되어 드래그해도 움직이지 않습니다.

옮긴 위치는 저장되어 Usage Dock을 껐다 켜도 같은 자리에 열립니다. 보조 모니터에 두었다면 그 모니터에 다시 열리고, 그 모니터가 연결되어 있지 않으면 주 모니터의 초기 위치에 열립니다. 모니터를 다시 연결하면 저장한 자리로 돌아갑니다. 처음 위치로 되돌리려면 위젯을 우클릭해 **창 위치 초기화**를 선택하세요.

## 아이콘에 마우스만 올려 확인하기

<img src="docs/win-tray-hover.png" alt="Windows 작업표시줄의 트레이 아이콘에 마우스를 올렸을 때 열리는 Claude와 Codex 한도 요약" width="440">

사진 아래쪽은 Windows 작업표시줄입니다. **∧ 바로 오른쪽**에 있는 초록색·주황색 막대 두 개가 Usage Dock 아이콘입니다. 이 아이콘에 포인터를 올리면 작은 창에 **5시간 한도와 주간 한도**, Claude의 **Fable 한도**가 표시됩니다. 아이콘이 숨겨져 있으면 알림 영역의 **∧**를 누르세요. 아이콘을 클릭하면 위젯을 열고 닫습니다.

## 우클릭으로 표시할 서비스 선택하기

<img src="docs/win-menu.png" alt="위젯 우클릭 메뉴 맨 위에 있는 Codex, Claude, Claude Fable 사용량 체크 항목" width="440">

위젯을 우클릭하면 맨 위에 서비스 체크 항목이 나타납니다. **Claude Fable 사용량**은 Claude 카드의 Fable 줄을 켜고 끄며, Claude를 해제하면 회색으로 바뀝니다. 작은 요약 창, 요약 막대, 트레이 아이콘에서도 선택할 수 있습니다. 이름을 클릭하면 체크가 바뀝니다. 체크된 서비스만 위젯과 요약에 표시되며, 해제한 서비스는 자동 전송도 멈춥니다. 둘 다 해제해도 트레이 아이콘에서 다시 켤 수 있습니다.

## 5시간 초기화 자동 메시지 켜기·끄기

<img src="docs/win-auto-message.png" alt="위젯 상단에서 새로고침 버튼 왼쪽의 초록색 자동 메시지 스위치를 빨간 테두리로 강조한 화면" width="440">

사진의 **빨간 테두리 안에 있는 스위치**를 누르면 자동 메시지를 켜거나 끌 수 있습니다. 기본값은 **켜짐**이며, 사진처럼 초록색이면 켜진 상태입니다.

켜 두면 표시 중인 각 서비스의 **5시간 한도가 초기화될 때**, Usage Dock이 해당 서비스에 **“연결 확인입니다. 확인이라고만 답해 주세요.”**라는 메시지를 자동으로 한 번 보냅니다. Claude와 Codex의 초기화 시각은 각각 추적합니다. 전송 시 해당 계정의 사용량이 소모될 수 있습니다.

스위치를 끄면 사용량 조회만 계속됩니다. 선택은 재실행 후에도 유지됩니다.

## 단축키

새로고침 단축키는 Windows에서 **Ctrl+Alt+Shift+Q**, macOS에서 **⌃⌥⇧Q**입니다. 위젯이 숨겨져 있어도 동작합니다.

## 설치 위치, 소스 빌드, 제거

**Windows**: 사용자별 설치 경로는 `%LOCALAPPDATA%\UsageDock`이며 설정도 이 폴더에 저장됩니다. 소스에서 빌드하려면 **Build.cmd**를 실행하세요. Windows의 .NET Framework 4.x C# 컴파일러를 사용합니다. 제거하려면 위젯을 우클릭해 **종료**를 선택하고 설치 폴더와 바탕 화면의 **Usage Dock** 바로가기를 삭제합니다. **Win+R → shell:startup**에서 같은 이름의 바로가기도 삭제합니다.

**macOS**: 앱은 `~/Applications/UsageDock.app`, 설정은 `~/Library/Application Support/UsageDock`에 있습니다. macOS 11 이상, Apple Silicon과 Intel Mac을 모두 지원합니다. 소스에서 빌드하려면 Xcode 명령줄 도구(`xcode-select --install`)를 설치하고 `bash mac/build.sh`를 실행하세요. 제거는 다음 한 줄입니다.

```bash
curl -fsSL https://raw.githubusercontent.com/mun9769/UsageDock/main/mac/install.sh | bash -s -- --uninstall
```
