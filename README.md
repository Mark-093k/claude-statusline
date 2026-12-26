# claude-statusline

Claude Code 상태줄 스크립트 (Windows, PowerShell 5.1).

```
폴더 my-project | 모델 Opus 5.5 (xhigh) | ⣿⣿⣿⣿⣀⣀⣀⣀⣀⣀⣀⣀⣀⣀⣀ 28% 112k/400k | 압축 1회 | CPU ⣿⣀⣀⣀⣀ 9% | 메모리 ⣿⣀⣀⣀⣀ 28% 36/127G
주간 ⣿⣿⣿⣿⣿⣀⣀⣀⣀⣀⣀⣀⣀⣀⣀ 35% | 초기화 12/28(월) 22:00
```

| 항목 | 내용 |
|---|---|
| 폴더 | 현재 작업 폴더 이름 |
| 모델 | 모델 이름(Fable 주황, Opus 연주황, 그 외 회색)과 effort(보라색, 높을수록 진하게) |
| 컨텍스트 | 사용률 게이지 15칸, 사용률, 컨텍스트 토큰 수/자동 압축 창 크기 |
| 압축 | 이 세션에서 컨텍스트가 압축된 횟수(자동·수동 모두) |
| 브랜치 | git 저장소일 때만 |
| CPU | 이 PC의 CPU 사용률. 직전 갱신 이후 평균 |
| 메모리 | 이 PC의 메모리 사용률과 사용량/전체(GB) |
| 주간 | 둘째 줄. 주간 사용 한도 대비 사용률과 초기화 시각(이 PC의 시간대) |

- 컨텍스트 사용률은 Claude Code가 주는 값 그대로입니다. 2.1.336부터 이 값은 모델의 전체 창이 아니라 **자동 압축 창** 대비 비율입니다. 자동 압축을 끄면 전체 창 대비입니다. 게이지가 차면 곧 자동 압축된다는 뜻입니다.
  - 1M 모델의 기본 자동 압축 창(`auto`)은 400k이고, 실제 압축은 그보다 조금 앞(약 367k)에서 일어납니다.
  - 창 크기는 입력에 없어서 토큰 수와 사용률로 역산합니다. 사용률이 정수라 세션 초반에는 범위가 넓지만, 다시 그릴 때마다 좁혀서 가장 둥근 값(100k, 50k 단위 순)을 보여 줍니다. `/autocompact`나 `CLAUDE_CODE_AUTO_COMPACT_WINDOW`로 바꾼 크기도 그대로 반영됩니다.
- 압축 횟수는 세션 기록 파일(`transcript_path`)의 `compact_boundary` 항목 수입니다. 매번 새로 추가된 부분만 읽습니다. 이 기록 형식은 공식 문서에 없는 내부 형식이라, Claude Code가 형식을 바꾸면 0으로 보일 수 있습니다.
- 컨텍스트 사용률이 70% 이상이면 게이지의 채워진 칸, 사용률, 토큰 수를 연한 빨강으로 표시합니다. 400k 창이라면 약 280k부터입니다.
- 주간 사용량은 Claude Code가 `rate_limits`를 줄 때만 나옵니다. 새 세션에서는 첫 응답을 받은 뒤부터 보입니다.
- CPU, 메모리, 주간 사용량은 50%를 넘으면 주황, 70%를 넘으면 연한 빨강으로 표시합니다.
- 상태줄은 Claude Code가 실행되는 PC의 값을 보여 줍니다. herdr 같은 원격 화면으로 볼 때도 그 PC의 값입니다.

## 설치

```powershell
gh repo clone Mark-093k/claude-statusline
powershell -NoProfile -ExecutionPolicy Bypass -File .\claude-statusline\install.ps1
```

`install.ps1`이 하는 일:

1. `statusline.ps1`을 `~\.claude\statusline.ps1`로 복사합니다.
2. `~\.claude\settings.json`의 `statusLine`만 이 스크립트로 바꾸고 `refreshInterval`을 5초로 둡니다.
   - 다른 설정과 파일 모양은 그대로 둡니다.
   - 바뀌는 파일은 `*.bak-<날짜시각>`으로 먼저 백업합니다.

갱신 주기를 바꾸려면 `-RefreshInterval 10`처럼 넘깁니다. 열려 있는 Claude Code는 설정 변경을 스스로 반영하고, 반영되지 않으면 다시 시작합니다.

## 업데이트

```powershell
cd claude-statusline
git pull
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

같은 내용이면 아무것도 바꾸지 않습니다.

## 참고

- 처음 실행할 때 CPU/메모리를 읽는 작은 DLL을 `%LOCALAPPDATA%\claude-statusline\`에 컴파일해 두고 재사용합니다. 직전 CPU 측정값도 같은 폴더의 `cpu.txt`에 저장합니다.
- 세션별로 자동 압축 창 범위, 기록 파일을 읽은 위치, 압축 횟수를 `%LOCALAPPDATA%\claude-statusline\session\<세션 ID>.txt`에 저장합니다. 30일 동안 쓰이지 않은 파일은 새 세션이 시작될 때 지웁니다.
- Herdr 탭 바 위젯이 읽을 수 있게 사용량을 `~\.claude\usage-capture.txt`에 `<기록 시각> <5시간 %> <5시간 초기화> <주간 %> <주간 초기화>` 형식으로 저장합니다(시각은 epoch 초, 값이 없으면 `-`). 세션에 새 응답이 있을 때만 씁니다.
- WMI 대신 Windows API를 씁니다. WMI는 PC가 쉬다가 처음 부르면 몇 초씩 걸릴 때가 있어서입니다.
- 한 번 그리는 데 약 0.5초 걸립니다. 긴 세션을 처음 그릴 때는 기록 파일을 한 번 다 읽느라 조금 더 걸립니다.
- PowerShell 5.1은 BOM 없는 파일을 ANSI(한국어 Windows에서는 CP949)로 읽습니다. 그래서 `statusline.ps1`은 주석까지 ASCII만 씁니다. 한글 라벨은 코드 포인트로 만듭니다. 주석에 한글이 있으면 그 UTF-8 바이트가 줄바꿈을 삼켜 다음 줄까지 주석이 될 수 있습니다.

## 되돌리기

`~\.claude\settings.json.bak-*`과 `~\.claude\statusline.ps1.bak-*` 중 원하는 백업을 원래 이름으로 복사합니다. `%LOCALAPPDATA%\claude-statusline` 폴더는 지워도 됩니다.
