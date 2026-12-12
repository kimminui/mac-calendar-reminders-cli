# macagenda

Mac의 Apple 캘린더 일정과 미리 알림을 터미널에서 함께 조회하는 Swift CLI입니다. 사람은 표로, 스크립트와 로컬 AI 에이전트는 JSON으로 결과를 받을 수 있습니다.

[English](README.md) · [기여 안내](CONTRIBUTING.md) · [에이전트 스킬](skills/apple-agenda/SKILL.md) · [MIT 라이선스](LICENSE)

## 시작하기

macOS 14 이상과 Swift 6 개발 도구가 필요합니다. 일정이 저장된 Mac의 터미널에서 실행하세요.

```sh
git clone https://github.com/kimminui/mac-calendar-reminders-cli.git
cd mac-calendar-reminders-cli
swift build -c release
export PATH="$PWD/.build/release:$PATH"
macagenda doctor --json
```

위 PATH 설정은 현재 터미널 세션에 적용됩니다. 다른 앱에서 호출할 때는 빌드된 실행 파일의 전체 경로를 사용할 수 있습니다.

## 권한 설정

`doctor`와 `auth status`는 권한을 확인합니다. 아래 두 명령 중 필요한 서비스만 실행해 접근을 요청하세요.

```sh
macagenda auth request events
macagenda auth request reminders
```

이 버전은 조회 전용입니다. [macOS의 EventKit](https://developer.apple.com/documentation/eventkit/accessing-the-event-store)은 조회에도 서비스별 전체 접근 권한이 필요합니다. 권한을 거부했다면 시스템 설정 → 개인정보 보호 및 보안에서 캘린더와 미리 알림을 확인하세요. 에이전트가 실행할 때의 권한은 터미널과 다를 수 있습니다.

## 사용 예시

```sh
# 오늘의 일정과 오늘까지인 미완료 할 일
macagenda agenda

# 서울 시간 기준으로 지정한 날짜 조회
macagenda agenda --date 2026-12-14 --tz Asia/Seoul --json

# 한 서비스만 조회
macagenda agenda --only events
macagenda agenda --only reminders --include-completed

# 캘린더와 미리 알림 목록의 ID 확인
macagenda calendars --json
macagenda lists --json

# 원하는 목록만 선택
macagenda agenda --only reminders --list-id ID --json
```

`--calendar-id`와 `--list-id`를 여러 번 지정할 수 있습니다. 조회일과 겹치는 일정, 해당 날짜에 기한이 있는 미리 알림을 표시합니다. 취소된 일정과 기한이 없는 할 일은 제외합니다. 완료 항목까지 포함하면 선택한 목록을 로컬에서 전부 읽고 기한으로 필터링하므로 시간이 더 걸릴 수 있습니다.

기본 통합 조회는 두 서비스에 모두 접근할 수 있어야 합니다. 한쪽만 승인했다면 `--only`로 해당 서비스를 지정하세요. 권한 부족이나 조회 오류를 빈 일정으로 처리하지 않습니다.

JSON 출력에는 `schemaVersion`, `ok`와 함께 성공 시 `data`, 실패 시 `error`가 들어갑니다. 종료 코드는 성공 시 0, 실행·권한 오류 시 1, 입력 오류 시 2입니다.

## 개발 참여

`Scripts/test.sh`로 개인 일정 접근 없이 테스트할 수 있습니다. 버그 제보와 기능 제안, PR을 환영합니다. 공개 글이나 테스트에는 실제 일정과 계정 정보 대신 가상의 예시를 사용하세요.
