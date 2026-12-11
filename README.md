# claude-statusline

Claude Code 상태줄 스크립트 (Windows, PowerShell 5.1).

```
폴더 OneDrive - Eisai | 모델 Opus 5.5 (xhigh) | ⣿⣿⣿⣿⣀⣀⣀⣀⣀⣀⣀⣀⣀⣀⣀ 30% | CPU ⣿⣀⣀⣀⣀ 9% | 메모리 ⣿⣀⣀⣀⣀ 28% 36/127G
```

| 항목 | 내용 |
|---|---|
| 폴더 | 현재 작업 폴더 이름 |
| 모델 | 모델 이름(Fable 주황, Opus 연주황, 그 외 회색)과 effort(보라색, 높을수록 진하게) |
| 컨텍스트 | 사용률 게이지 15칸 |
| 브랜치 | git 저장소일 때만 |
| CPU | 이 PC의 CPU 사용률. 직전 갱신 이후 평균 |
| 메모리 | 이 PC의 메모리 사용률과 사용량/전체(GB) |

- CPU와 메모리는 50%를 넘으면 주황, 70%를 넘으면 연한 빨강으로 표시합니다.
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
- WMI 대신 Windows API를 씁니다. WMI는 PC가 쉬다가 처음 부르면 몇 초씩 걸릴 때가 있어서입니다.
- 한 번 그리는 데 약 0.4~0.5초 걸립니다.
- PowerShell 5.1은 BOM 없는 파일을 ANSI로 읽습니다. 그래서 `statusline.ps1`의 한글 라벨은 문자열로 쓰지 않고 코드 포인트로 만듭니다. 한글은 주석에만 있습니다.

## 되돌리기

`~\.claude\settings.json.bak-*`과 `~\.claude\statusline.ps1.bak-*` 중 원하는 백업을 원래 이름으로 복사합니다. `%LOCALAPPDATA%\claude-statusline` 폴더는 지워도 됩니다.
