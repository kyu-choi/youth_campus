# 청춘캠퍼스 시스템 아키텍처

## 1. 목적과 범위

이 문서는 현재 배포 구조와 코드 의존성을 설명하고, 기존 기술 스택 안에서의 목표 계층을 정의한다. 현재 구현과 목표 구조를 혼합하지 않는다. DB 객체의 상세 명세는 [DATABASE_DESIGN.md](DATABASE_DESIGN.md), 서비스 정책은 [PROJECT_GUIDELINES.md](PROJECT_GUIDELINES.md)를 참조한다.

## 2. 현재 시스템 구성

```mermaid
flowchart LR
  subgraph Browser[사용자 브라우저]
    HTML[정적 HTML]
    CSS[CSS]
    JS[Vanilla JS]
    SBJS[Supabase JS v2 CDN]
  end

  CF[Cloudflare Pages] --> HTML
  CF --> CSS
  CF --> JS
  CDN[jsDelivr] --> SBJS
  HTML --> JS
  JS --> SBJS
  SBJS --> REST[Supabase Data API]
  SBJS --> AUTH[Supabase Auth]
  SBJS --> STORAGE[Supabase Storage]
  REST --> PG[(PostgreSQL + RLS)]
  AUTH --> PG
  STORAGE --> BUCKET[(application-files)]
  JS -. 관리자 브라우저만 .-> COMFY[localhost ComfyUI]
```

### Cloudflare Pages 역할

- HTML, CSS, JavaScript, 이미지 자산 정적 제공
- 정적 배포 대상은 `public/` 하나로 제한한다.
- 저장소에는 Pages build command, Functions, `_headers`, `_redirects` 설정이 없다. Dashboard에서 Build output directory=`public`, Production branch=`main`을 사용한다.
- 원격 Dashboard 설정은 repository에서 확인·변경할 수 없으므로 Preview 검증 후 사용자가 직접 전환한다.

### Supabase 역할

- PostgreSQL/Data API: 신청, 일정, 참가자, 후기, 관리자 allowlist, 운영 setting
- Auth: 관리자 이메일/비밀번호 session
- Storage: private `application-files` bucket의 증빙·사진·AI 캐릭터 파일
- RLS/GRANT/RPC: 공개/관리자 접근 제어
- pg_cron: 탈락 신청 삭제 함수 예약을 시도하는 로컬 migration 존재

## 3. 현재 Repository 구조

```text
.
├── AGENTS.md
├── README.md
├── docs/
│   └── archive/
├── public/
│   ├── index.html
│   ├── review.html
│   ├── admin.html
│   ├── review-admin.html
│   ├── instagram.svg
│   └── src/
│       ├── assets/
│       ├── styles/
│       └── js/
│           ├── config/
│           ├── dom/
│           ├── services/
│           ├── ui/
│           └── pages/
└── supabase/
    ├── functions/
    └── migrations/
```

`tests/`, `scripts/`, `api/`, `core/`, `features/`는 아직 실제 코드가 없어 빈 디렉터리를 만들지 않았다.

## 4. 페이지 진입점

| 페이지 | 목적 | script 순서와 진입점 |
|---|---|---|
| `public/index.html` → `/` | 랜딩, 신청 닫힘/폼, 정보 | CDN → config → DOM → client/services → UI → `pages/home-page.js` |
| `public/review.html` → `/review.html` | 후기와 애프터 신청 | CDN → config → client/review service → renderer → `pages/review-page.js` |
| `public/admin.html` → `/admin.html` | 신청·결제·선정·참가자·1:1 매칭 관리 | CDN → config → client → `pages/application-admin-page.js` |
| `public/review-admin.html` → `/review-admin.html` | 후기, 득표, 선택 흐름, 상호 선택 관리 | CDN → config → client → `pages/review-admin-page.js` |

모든 script는 `defer`로 실행되며 HTML 순서가 현재 dependency graph다. ES module/build system은 사용하지 않는다.

## 5. 현재 JavaScript 모듈 구조

```mermaid
flowchart TD
  P[pages] --> UI[ui renderers]
  P --> S[services]
  P --> C[config]
  P --> D[dom]
  UI --> S
  UI --> C
  S --> CLIENT[supabase-client]
  S --> C
  CLIENT --> SDK[window.supabase]
  D --> DOM[Browser DOM]
  UI --> DOM
```

### 현재 책임

- `config`: 랜딩/fom schema/Supabase/ComfyUI 선언
- `dom`: 랜딩 element lookup
- `services`: Supabase query와 business orchestration이 함께 있음
- `ui`: DOM 생성, local form state, validation, service 호출
- `pages`: bootstrap. 단, 두 관리자 page 파일은 data access·business rule·rendering까지 포함한 큰 controller다.

### 현재 문제

- service와 Data Access 경계가 없고 table/view 이름이 service에 직접 노출된다.
- UI renderer가 submit service를 직접 호출해 page orchestration과 결합된다.
- 관리자 page는 인증, query, mapping, filter, DOM, ComfyUI를 한 파일에서 처리한다.
- 전역 namespace와 script 순서 때문에 dependency를 정적으로 검증하기 어렵다.
- `getSupabaseClient()`가 호출마다 새 client를 만든다.

## 6. 기능별 현재 경계

Phase 1-1은 2026-12-01 Production DB와 public 프런트에 반영했다. 공개 후기의 참가자 조회는 기존 View 대신 `get_review_participants(p_date_id)` RPC를 사용한다. RPC는 참가자 ID/번호/성별만 반환하며 개인정보는 기존 관리자 `application_submissions`/`review_submissions` 조회와 invoker 관리자 View 경로에 남는다. 신규 후기의 타인 개인정보 snapshot과 reviewer_submission_id는 생성하지 않는다. 관리자 화면은 기존 후기/신청 원본과 번호 기반 매칭 로직을 유지한다. 본인 인증은 미구현이며 상세 계약·배포/미검증 결과는 [Phase 1-1 보고서](PHASE1_1_ACCESS_PRIVACY.md)를 따른다.

| 기능 | 관련 코드 | DB/외부 경계 |
|---|---|---|
| 랜딩 | site config, content service, hero/Instagram/links/contact renderer | 선택적 landing tables(운영에는 없음), site setting |
| 신청 | application config/renderer/service | settings, dates, applications, Storage |
| 신청 관리자 | application admin page | Auth, admin RPC, applications, participants, Storage, ComfyUI |
| 후기 | review config/renderer/service/page | review dates View, participant View, reviews |
| 후기 관리자 | review admin page | Auth, admin RPC, reviews |
| 공통 | Supabase config/client, CSS tokens | Supabase SDK/CDN |

매칭은 별도 feature가 아니라 신청 관리자와 후기 관리자 내부 로직에 분산되어 있다.

## 7. 주요 호출 흐름

### 랜딩과 신청 상태

```mermaid
sequenceDiagram
  participant B as Browser
  participant P as home-page
  participant C as content service
  participant A as application service
  participant S as Supabase

  B->>P: defer scripts 완료
  par 콘텐츠
    P->>C: getLandingContent()
    C->>S: landing tables SELECT
    S-->>C: 현재는 table 없음 오류
    C-->>P: static fallback
  and 신청 상태
    P->>A: isApplicationOpen()
    A->>S: site_settings SELECT
    S-->>A: enabled=false
  end
  P->>B: 랜딩 + 비활성 버튼 + 닫힘 화면 렌더
```

### 신청 제출

```mermaid
sequenceDiagram
  participant U as User
  participant UI as application renderer
  participant SV as application service
  participant ST as Storage
  participant DB as Data API/RLS

  U->>UI: 필드/파일 입력
  UI->>UI: client validation
  UI->>SV: submitApplication
  SV->>DB: application_open 재확인
  alt 닫힘/오류
    DB-->>SV: false/error
    SV-->>UI: 신청 기간 아님
  else 열림
    SV->>ST: 파일 순차 upload
    SV->>DB: date lookup
    SV->>DB: application INSERT
    DB-->>SV: RLS 결과
    SV-->>UI: 성공/오류
  end
```

### 관리자 인증과 데이터

```mermaid
sequenceDiagram
  participant A as Admin Browser
  participant AU as Supabase Auth
  participant RPC as is_application_admin
  participant DB as Data API

  A->>AU: signInWithPassword
  AU-->>A: session
  A->>RPC: 관리자 여부
  RPC-->>A: active email match
  alt 관리자
    A->>DB: SELECT/UPDATE/UPSERT
    DB-->>A: RLS 허용 결과
  else 일반 authenticated
    A-->>A: 로그인 화면/권한 오류
  end
```

### 후기 제출

```mermaid
sequenceDiagram
  participant U as Participant
  participant UI as review renderer
  participant S as review service
  participant V as Public Views
  participant R as review_submissions

  UI->>V: 활성 행사 조회
  U->>UI: 행사/성별/참가번호 선택
  UI->>V: 행사 참가자 조회
  V-->>UI: 현재 이름/카카오 ID 포함
  U->>UI: 후기와 1~3순위 입력
  UI->>S: submitReview
  S->>V: 참가자 context 재조회
  S->>R: 공개 INSERT
  R-->>UI: 완료/오류
```

이 흐름의 공개 개인정보와 서버 검증 부족은 현재 구조 설명이지 목표 설계가 아니다.

## 8. 인증·권한·상태·오류

### 인증과 권한

- 일반 공개 요청은 publishable key와 anon role을 사용한다.
- 관리자 로그인 session은 authenticated role을 사용한다.
- `is_application_admin()`과 RLS가 email allowlist를 확인한다.
- Storage file read/update/upload는 application-files와 관리자 판별로 제한한다.
- 공개 participant Views와 후기 INSERT는 현재 과도하게 열려 있다.

### 상태 관리

- 공개 form state는 renderer closure의 `values`, current page, participants 배열이다.
- 관리자 state는 page controller의 rows, filtered rows, selected row, sort/filter 값이다.
- 영속 상태는 Supabase가 source이며 별도 global state library는 없다.
- multi-step write는 transaction이 아니므로 application upload/insert와 selection/participant 생성에 부분 성공 가능성이 있다.

### 오류 처리

- application availability 조회는 오류 시 닫히는 fail-closed다.
- landing content는 정적 데이터로 fallback한다.
- 공개 form은 사용자에게 일반화된 오류 메시지, console에는 raw error를 남긴다.
- 관리자는 일부 Supabase `error.message`를 직접 표시한다.
- 목표는 service가 PII 없는 오류 코드로 변환하고 UI가 사용자 메시지와 재시도를 결정하는 것이다.

## 9. 목표 아키텍처

현재 무빌드 전역 방식을 유지하면서 책임을 점진적으로 나눈다.

```mermaid
flowchart TD
  PAGE[Page Layer
bootstrap/controller] --> FEATURE[Feature Layer
application/review/matching/admin]
  PAGE --> UI[UI Layer
render/accessibility]
  FEATURE --> SERVICE[Service Layer
use cases/validation/orchestration]
  SERVICE --> API[Data Access Layer
tables/views/RPC/storage]
  API --> CORE[Core
client/status/error contracts]
  UI --> CORE
  FEATURE --> CORE
  CORE --> CONFIG[Config]
```

### 목표 의존성 규칙

- UI는 Supabase table/view를 모른다.
- Page는 구체적인 DOM mount와 feature lifecycle만 조합한다.
- Feature는 한 기능의 state와 event를 소유한다.
- Service는 business use case와 transaction boundary를 정의한다.
- API는 Supabase query shape와 오류 원본을 캡슐화한다.
- Core는 정말 공유되는 순수 상수/validator/error만 가진다.
- Config는 값만 제공하고 다른 계층을 호출하지 않는다.

### 목표 디렉터리(필요 시 점진 생성)

```text
public/src/js/
├── config/
├── core/
├── api/
├── services/
├── features/
│   ├── application/
│   ├── review/
│   ├── matching/
│   └── admin/
├── ui/
└── pages/
```

한 feature에서 한 파일만 필요한 동안에는 하위 디렉터리를 만들지 않는다. 공통화는 최소 두 실제 사용처가 있고 contract가 같은 경우에만 한다.

## 10. 테스트 구조 목표

현재 자동 테스트 framework와 `tests/`는 없다. 도입 승인이 나면 다음 책임 기준으로 구성한다.

```text
tests/
├── unit/          # 순수 mapping, validation, status transition
├── integration/   # Supabase role/API contract, Storage failure
└── e2e/           # 네 페이지 desktop/mobile 주요 흐름
```

- unit: 개인정보 없는 합성 fixture만 사용
- integration: 격리 Supabase branch/project, 역할별 permission matrix
- E2E: Cloudflare preview와 application closed 상태를 기본 fixture로 사용
- production write를 테스트로 수행하지 않는다.

## 11. 배포 구조와 `public/` 전환

### 현재

- build step이 없고 `public/`의 HTML이 상대 경로로 같은 디렉터리의 `src/`와 `instagram.svg`를 참조한다.
- 브라우저에서 파일을 직접 열 수 있으나 Supabase/CDN/History 동작 검증은 HTTP server가 더 정확하다.
- repository 내부 이동은 완료되었지만 Cloudflare 원격 설정은 변경하지 않았다.
- Pages Functions, `_headers`, `_redirects`, 코드 기반 Auth redirect URL은 현재 저장소에 없다.

### 안전한 전환 순서

1. 현재 production deployment와 Dashboard 설정을 캡처하고 rollback 기준 deployment를 기록한다.
2. Preview branch/deployment의 Build output directory를 `public`로 설정한다. build command는 기존 정적 방식대로 비워 둔다.
3. `/`, `/index.html`, `/review.html`, `/admin.html`, `/review-admin.html`과 모든 local asset의 200 응답을 확인한다.
4. 신청 닫힘, 관리자 로그인 화면, 후기 화면, PC/모바일 layout과 console을 확인한다. 운영 DB write는 하지 않는다.
5. Preview artifact에 `docs/`, `supabase/`, `AGENTS.md`, README, SQL, `.temp`가 없는지 확인한다.
6. Supabase Auth Site URL/redirect allowlist에 영향을 주는 redirect 기반 로그인은 현재 없지만 Dashboard 값을 확인한다.
7. Production branch=`main`, Build output directory=`public`로 변경하고 production deploy를 실행한다.
8. 위 smoke test를 반복하고 문제가 없을 때 기존 root output 설정을 폐기한다.

### 복구

1. Pages Dashboard의 Build output directory를 이전 값 `.`으로 되돌린다.
2. 구조 변경 전 정상 production deployment를 rollback/redeploy한다.
3. CDN cache 이후 네 URL과 정적 asset을 재확인한다.
4. DB/RLS 변경은 없으므로 database rollback은 수행하지 않는다.

## 12. 문서와 구조 변경 규칙

- 새 page entry나 script 순서를 바꾸면 이 문서의 페이지 표와 dependency graph를 갱신한다.
- DB call 위치를 옮겨도 table/RPC contract가 바뀌면 DATABASE_DESIGN을 갱신한다.
- 기능 권한이나 business rule이 바뀌면 PROJECT_GUIDELINES를 갱신한다.
- 배포 대상 디렉터리를 바꿀 때에는 repository 이동과 Cloudflare 설정을 하나의 검증 가능한 변경으로 처리한다.

Phase 1-1에서는 `supabase/tests/`(합성 schema/fixture/계약 및 mock 브라우저 검증), `supabase/verification/`(metadata 비교), `supabase/recovery/`(비공개 제한을 유지하는 containment SQL)를 추가한다. 이들은 `public/` 밖의 운영/검증 자료이며 배포 대상과 페이지 script 순서는 바뀌지 않는다.

## 13. 독립 DEV 환경(사용자 승인으로 구축)

| 환경 | Project ID / API origin | 프런트 / 권한 |
|---|---|---|
| PROD | `zvyjsibehrbpcmeztkln` / `https://zvyjsibehrbpcmeztkln.supabase.co` | 기존 `public/`와 Cloudflare. 기본 catalog 읽기 전용, 명시 승인 범위의 운영 변경만 허용. Phase 1-1 DB 적용 완료 |
| DEV | `byxpuzwamddaemzdquwu` / `https://byxpuzwamddaemzdquwu.supabase.co` | `.cache/youth-campus-dev/public/`, localhost:8081. 승인된 합성 테스트만 허용 |

`supabase/development/environment.json`은 DEV URL/ref/publishable key와 검토된 migration hash만 담는 비밀이 아닌 manifest다. `dev-tools.py prepare-public`은 기존 `public/`을 복사하고 config의 URL/key만 바꾼다. `.env`를 브라우저가 읽도록 변경하거나 새 runtime/library를 추가하지 않는다. 복사본 config는 localhost에서만 실행되며 도구는 복사본의 PROD URL/secret 혼입을 검사한다. `serve`는 검증한 복사본만 127.0.0.1에 제공한다. 현재 운영 public/ 설정과 script 순서는 바뀌지 않는다.

`dev-baseline.sql`은 metadata 기반 신규 DEV bootstrap이며 과거 migration replay가 아니다. 실제 Auth/Storage 시스템은 DEV 프로젝트가 제공한다. private schema `youth_campus_dev.environment`는 SQL 적용 대상 확인용 sentinel이며 웹에 노출하지 않는다. SQL 단독으로 네트워크의 project ref를 인증할 수는 없으므로 MCP의 명시적 project_id 검증도 필수다. 운영처럼 이미 테이블이 있는 곳에서는 baseline의 빈 schema guard가 중단한다.

`integration`은 Python stdlib HTTP로 실제 Auth 로그인/refresh와 사용자 JWT를 사용한다. DEV Admin API secret은 계정/합성 fixture 준비·정리에만 사용하고 권한 검증 요청에는 쓰지 않는다. secret은 로컬 환경 변수 또는 숨김 입력으로 받고 저장/출력/정적 제공하지 않는다. 모든 요청과 signed URL은 DEV origin만 허용하며 redirect를 따라가지 않는다. 원격 실행은 사용자 승인과 `--allow-dev-writes`가 모두 필요하다. DEV baseline/Phase 1-1은 적용했고 실제 API 검증 결과는 Phase 보고서에 기록한다.

`--browser`는 기존 Playwright/Chrome으로 개발 복사본과 실제 DEV API를 연결한다. 계정 자격 증명은 자식 프로세스 stdin으로만 전달하고 server secret은 브라우저 프로세스에 상속하지 않는다. 로컬에 캐시한 실제 Supabase JS SDK를 사용하며 Auth/REST/Storage 응답을 mock하지 않는다. `--cleanup-transient`는 테스트가 실패해도 해당 실행의 Auth 계정·관리자 allowlist·PNG를 정리한다. 실행 ID가 있는 합성 DB 행은 향후 개발용 fixture로 구분하여 유지한다. 결과에는 비밀이나 signed URL을 저장하지 않는다.
