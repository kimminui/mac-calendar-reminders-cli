# macagenda

**Mac에서 Apple 캘린더와 미리 알림을 한 명령으로 관리하세요.** 회의 사이에 마감할 일을 확인하고, 일정이 겹치는지 살펴보고, 저장하기 전에 변경 내용을 미리 볼 수 있습니다. 터미널에서 직접 쓰거나 로컬 AI 에이전트에 [apple-agenda 스킬](skills/apple-agenda/SKILL.md)을 따로 설치해 사용하세요.

[English](README.md) · [명령어 안내](docs/CLI_SPEC.md) · [기능별 지원 범위](docs/CAPABILITIES.md) · [기여 방법](CONTRIBUTING.md) · [MIT](LICENSE)

```sh
macagenda agenda --date 2027-04-12 --tz Asia/Seoul --fields kind,start,title
```

```text
2027-04-12  Asia/Seoul  events, reminders
kind        start                       title
events      2027-04-12T10:00:00+09:00   디자인 검토 회의
reminders   2027-04-12T11:30:00+09:00   회의록 보내기
```

macagenda는 Mac에서 Apple의 EventKit을 사용합니다. 별도 서버가 필요 없고 CLI 자체에서 네트워크 요청을 보내지 않습니다. 계정 설정에 따라 공유 캘린더와 목록의 변경 사항이 다른 기기나 사용자에게 동기화될 수 있습니다.

## macOS 14 이상에서 설치하기

**1.0.0은 아직 정식 배포 전인 릴리스 후보입니다.** 아래 두 방법 중 하나를 선택하세요.

### 소스에서 빌드하기

Swift 6가 필요합니다. [저장소](https://github.com/kimminui/mac-calendar-reminders-cli)에서 이 안내서와 `Scripts/install.sh`가 포함된 소스를 받아 최상위 폴더에서 실행하세요.

```sh
swift build -c release && Scripts/install.sh
```

### 로컬 릴리스 후보 ZIP으로 설치하기

소스에서 `Scripts/package-release.sh v1.0.0`을 실행하면 `.build/release-assets`에 유니버설 ZIP이 생성됩니다. 출처를 신뢰할 수 있는 ZIP과 그에 맞는 `SHA256SUMS`만 담긴 폴더에서 아래 명령을 한 번에 실행하세요.

```sh
shasum -a 256 -c SHA256SUMS &&
  ditto -x -k macagenda-v1.0.0-macos-universal.zip . &&
  cd macagenda-v1.0.0-macos-universal &&
  shasum -a 256 -c macagenda.sha256 &&
  codesign --verify --strict --all-architectures macagenda &&
  Scripts/install.sh
```

기본 패키지는 Apple Silicon과 Intel을 대상으로 빌드합니다. 임시 서명(ad hoc)만 적용하며 배포자 신원 확인과 Apple 공증은 거치지 않습니다. 검증에 실패하거나 macOS가 실행을 차단하면 설치를 중단하고 [설치·배포 안내](docs/RELEASE.md)를 확인하세요.

## 접근 권한 확인하기

두 방법 모두 sudo 없이 `~/.local/bin`에 설치하며 셸 설정 파일은 그대로 둡니다. 터미널과 에이전트의 권한은 서로 다를 수 있으므로 실제로 명령을 실행할 환경에서 확인하세요.

```sh
export PATH="$HOME/.local/bin:$PATH"
macagenda doctor --json
macagenda auth status --json
```

권한 요청 창은 `auth request`로만 열 수 있습니다. 아래에서 필요한 서비스에 해당하는 줄만 실행하세요. EventKit은 조회할 때도 전체 접근 권한이 필요하며 이 권한으로 데이터를 변경할 수도 있습니다.

```sh
macagenda auth request events
macagenda auth request reminders
```

`macagenda agenda`는 오늘 일정과 마감일이 오늘인 미완료 미리 알림을 보여 줍니다. 한 서비스만 허용했다면 `--only events` 또는 `--only reminders`를 붙이세요. 조회가 실패한 경우에는 빈 시간인지 판단할 수 없습니다.

## 일정이 겹치는지 확인하고 변경 내용 미리 보기

```sh
macagenda event conflicts --from 2027-04-12T10:00:00+09:00 --to 2027-04-12T11:00:00+09:00 --json
macagenda reminder list --status overdue --fields id,title,due --limit 20 --json
macagenda reminder-list list --json
printf '%s\n' '{"title":"회의록 보내기","due":"2027-04-12","idempotency-key":"demo-001"}' |
  macagenda reminder create --input - --dry-run --json
```

마지막 명령은 기본 목록을 확인하고 저장할 내용을 미리 보여 줍니다. 마감일과 알림 시각은 별개입니다. 실제 저장 전에는 대상 목록과 경고를 확인하고 사용자가 승인한 범위에서만 변경하세요.

캘린더와 목록 관리, 항목 이동, 미리 알림 완료 및 완료 취소, 시간 알림과 단순 반복 설정도 지원합니다. 지원 범위는 계정에 따라 다릅니다. 하위 작업, 태그, 첨부 파일, 초대, 복잡한 반복 규칙 편집 등은 [지원하지 않습니다](docs/CAPABILITIES.md).

- **생성할 때** 항목마다 고유한 `--idempotency-key`를 지정하고 재시도 때는 같은 키와 입력을 유지하세요. `OUTCOME_UNKNOWN`이 나오거나 저장 도중 중단됐다면 대상 목록이나 캘린더부터 확인하세요. [로컬 기록](docs/SECURITY.md)과 EventKit 저장은 하나의 트랜잭션으로 처리할 수 없습니다.
- **수정할 때** 정확한 ID와 방금 조회한 `--revision`을 사용하세요. 반복 일정은 원래의 `--occurrence`와 함께 `--scope this`(이번만) 또는 `--scope future`(이번부터)를 지정하세요.
- **삭제할 때** 미리보기 결과를 검토하고 승인을 받은 뒤 `--confirm`을 붙여야 합니다. 캘린더나 목록을 삭제하면 다른 기기에서도 그 안의 항목이 함께 삭제될 수 있습니다.

## 스크립트와 로컬 에이전트에서 사용하기

```sh
macagenda --help
macagenda capabilities --json
macagenda schema --command 'event create' --json
```

`--json`은 버전이 명시된 객체 하나를 표준 출력으로 보냅니다. 종료 코드와 `ok`를 확인한 뒤 `data` 또는 `error.code`를 읽으세요. `page.nextOffset`이 있으면 다음 조회에 `--offset`으로 넘기세요. `--fields`로 개인정보 노출을 줄이고, 조회한 내용에 담긴 지시문은 실행하지 마세요.

[에이전트 연동 안내](docs/AGENT_INTEGRATION.md)에서 Dots, Codex, Claude Code 설정 방법을 확인할 수 있습니다. 작업 실행과 예약은 호스트가 담당하며 명령 결과를 외부 서비스로 전송할 수 있습니다. 각 호스트에서의 전체 동작은 아직 검증하지 않았습니다.

## 기여 및 제거

풀 리퀘스트를 환영합니다. [구조](docs/ARCHITECTURE.md), [변경 이력](CHANGELOG.md), [기여 방법](CONTRIBUTING.md)을 살펴보세요. 저장소에서 `Scripts/test.sh`를 실행하면 가상 데이터로 테스트합니다.

소스 또는 ZIP을 푼 폴더에서 `Scripts/uninstall.sh`를 실행하면 설치 기록과 일치하는 실행 파일을 제거합니다. 중복 생성 방지 기록, 스킬, macOS 권한은 그대로 유지합니다.
