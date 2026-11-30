# 청춘캠퍼스 프로젝트 감사 보고서

## 1. 범위와 판정 기준

- 기준 커밋: `adb0691` (2026-11-30 확인)
- 대상: Git 추적 파일 전체, HTML/CSS/JavaScript 실행 경로, 로컬 SQL, 운영 Supabase의 읽기 전용 메타데이터
- 비대상: 실제 신청자·후기 행, 사진·연락처·비밀번호·비밀 키, Cloudflare/GitHub 계정 설정
- 표기:
  - **확인**: 소스 또는 운영 메타데이터로 직접 확인한 사실
  - **추정**: 배포 설정이나 실제 데이터가 없어 검증이 필요한 판단
- 이번 감사에서는 서비스 코드, DB, 배포 설정을 변경하지 않았다.
- 후속 repository 구조화에서 page entry는 `src/js/pages/`로 이동했다. 이 문서는 발견 당시 근거를 보존하며 현재 경로는 [SYSTEM_ARCHITECTURE.md](SYSTEM_ARCHITECTURE.md)를 따른다.

## 2. 서비스 개요

빌드 단계가 없는 정적 다중 페이지 애플리케이션이다. 브라우저가 `defer` 순서로 전역 네임스페이스 `window.CheongchunCampus`에 설정·서비스·UI 함수를 적재하고, Supabase JS v2 CDN 클라이언트가 Database/Auth/Storage에 직접 접근한다.

```mermaid
flowchart LR
  U[일반 사용자] --> CF[Cloudflare Pages 정적 파일]
  A[관리자] --> CF
  CF --> H[index.html / review.html]
  CF --> AH[admin.html / review-admin.html]
  H --> JS[Vanilla JS 전역 모듈]
  AH --> JS
  JS --> API[Supabase Data API]
  JS --> AUTH[Supabase Auth]
  JS --> ST[Supabase Storage]
  API --> PG[(PostgreSQL + RLS)]
  AUTH --> PG
  ST --> OBJ[(application-files)]
  AH -. 관리자 브라우저에서만 .-> CUI[로컬 ComfyUI :8188]
```

### 핵심 데이터 흐름

1. 랜딩: `main.js`가 정적 설정과 `site_settings.application_open`을 병렬 조회한다. 원격 랜딩 콘텐츠 조회에 실패하면 정적 설정으로 대체한다.
2. 신청: 설정 조회 → 동적 폼 → 파일을 Storage에 순차 업로드 → 선택 날짜 조회 → `application_submissions` INSERT 순서다.
3. 후기: 활성 행사 View 조회 → 공개 참가자 View 조회 → 참가자/선택 정보를 클라이언트에서 결합 → `review_submissions` INSERT 순서다.
4. 관리자: Auth 이메일/비밀번호 로그인 → `is_application_admin()` RPC 확인 → RLS가 허용한 신청/후기 조회와 상태 수정, 참가자 upsert를 수행한다.
5. 신청 중단: UI와 서비스의 fail-closed 검사에 더해 `application_submissions` 및 `storage.objects`의 RESTRICTIVE INSERT 정책이 `application_open=false`를 강제한다.

## 3. 디렉터리와 파일 역할

| 경로 | 역할 | 상태 |
|---|---|---|
| `index.html` | 랜딩, 신청 SPA 해시 화면, 정보 페이지 진입점 | 사용 중 |
| `review.html` | 후기/애프터 공개 폼 진입점 | 사용 중 |
| `admin.html` | 신청자 관리 진입점 | 사용 중 |
| `review-admin.html` | 후기 및 상호 선택 관리 진입점 | 사용 중 |
| `src/js/config/` | 랜딩·신청·후기·Supabase·ComfyUI 설정 | 사용 중 |
| `src/js/services/` | Supabase 클라이언트, 신청/후기/랜딩 데이터 접근 | 사용 중 |
| `src/js/ui/` | DOM 기반 랜딩·폼 렌더링 | 사용 중 |
| `src/js/dom/` | 랜딩 DOM 참조 수집 | 사용 중 |
| `src/js/pages/application-admin-page.js` | 신청 목록, 상세, 상태, 매칭, 파일, ComfyUI | 사용 중, 1,400줄 이상 |
| `src/js/pages/review-admin-page.js` | 후기 목록, 통계, 선택 흐름, 매칭 결과 | 사용 중, 600줄 이상 |
| `src/styles/main.css` | 공개 화면 CSS import 진입점 | 사용 중 |
| `src/styles/admin.css` | 두 관리자 화면 공통 스타일 | 사용 중, 1,200줄 이상 |
| `src/assets/campus-blossom.jpg` | 랜딩 신뢰 카드 배경 | 사용 중 |
| `instagram.svg` | 랜딩 인스타그램 아이콘 | 사용 중 |
| 해시 이름 SVG | Instagram 아이콘과 유사한 별도 파일 | **참조 없음** |
| `supabase/migrations/` | 로컬 스키마·정책·데이터 변경 이력 | 사용 중이나 운영 migration history와 불일치 |
| `supabase/.temp/` | CLI 링크/버전/접속 메타데이터 | Git에 추적됨; 배포 제외 필요 |
| 루트의 3개 업무 Markdown | 스키마 아이디어·필드 설명·운영 메모 | 앱 실행에는 미사용; 공개 배포 가능성 점검 필요 |

### 추적 파일 상세 카탈로그

| 파일/그룹 | 실제 참조 또는 내용 기준 역할 |
|---|---|
| `.gitignore` | 현재 빈 파일. 로컬/배포 제외 규칙이 없다. |
| `README.md` | 로컬 실행, Supabase 연결, 관리자, 신청 on/off 설명. 실제 구조 일부가 누락된 상태다. |
| `새로운구조.md` | dates/event participants/선정·삭제에 관한 초기 요구 메모 |
| `입력정보.md` | application_submissions 컬럼 설명 문서 |
| `협상내용.md` | 카카오 매칭·미매칭 환불 운영 메모 |
| `src/js/config/site-config.js` | 랜딩 정적 fallback 콘텐츠와 quick link/contact URL |
| `src/js/config/application-config.js` | 다단계 신청 필드, 조건, 동의/개인정보 문구 |
| `src/js/config/review-config.js` | 후기/애프터 필드와 동의 문구 |
| `src/js/config/supabase-config.js` | 공개 project URL/key와 table/view/bucket 이름 |
| `src/js/config/comfyui-config.js` | 관리자 브라우저가 접근할 로컬 ComfyUI workflow 설정 |
| `src/js/dom/landing-elements.js` | index의 동적 DOM element lookup |
| `src/js/services/supabase-client.js` | Supabase 활성 여부와 client factory |
| `src/js/services/campus-content-service.js` | 원격 랜딩 콘텐츠 조회 및 정적 fallback merge |
| `src/js/services/application-form-service.js` | 신청 상태/날짜 조회, 파일 업로드, 신청 INSERT |
| `src/js/services/review-form-service.js` | 후기 날짜/참가자 조회, 후기 enrichment/INSERT |
| `src/js/ui/render-hero.js` | hero 텍스트 렌더링 |
| `src/js/ui/render-instagram.js` | Instagram 카드 상태/링크 렌더링 |
| `src/js/ui/render-quick-links.js` | 랜딩 버튼, 내부 navigation event, 신청 닫힘 표시 |
| `src/js/ui/render-contact.js` | 문의 footer 렌더링 |
| `src/js/ui/render-application-form.js` | 조건부 다단계 신청 UI, client validation, 제출 상태 |
| `src/js/ui/render-review-form.js` | 후기 폼, 날짜/참가자 dynamic option, 제출 상태 |
| `src/js/pages/home-page.js` | index bootstrap과 hash 기반 view navigation |
| `src/js/pages/application-admin-page.js` | 신청 관리자 전체 controller, 파일 signed URL, 매칭, ComfyUI |
| `src/js/pages/review-admin-page.js` | 후기 관리자 전체 controller, 통계/상호 선택 계산 |
| `src/js/pages/review-page.js` | review renderer bootstrap |
| `src/styles/tokens.css` | 공개 페이지 design token |
| `src/styles/base.css` | reset/body/page view 기본값 |
| `src/styles/components.css` | 랜딩 공통 카드/버튼/신뢰·진행 component |
| `src/styles/landing.css` | hero와 랜딩 shell |
| `src/styles/application.css` | 신청 다단계 폼 |
| `src/styles/info.css` | 정보/FAQ/프로그램 안내 |
| `src/styles/review.css` | 후기 폼과 Kakao action |
| `src/styles/main.css` | 위 공개 CSS import 순서 정의 |
| `src/styles/admin.css` | 신청/후기 관리자 desktop/mobile 전체 스타일 |
| `supabase/functions/.gitkeep` | 비어 있는 Edge Function 디렉터리 유지용 |
| `supabase/migrations/.gitkeep` | migration 디렉터리 유지용 |
| `supabase/.temp/*` | Supabase CLI project link, pooler endpoint와 component version metadata |

### SQL migration 카탈로그

| Migration | 역할 |
|---|---|
| `202604260001_application_submissions.sql` | 신청 table, 초기 RLS, private Storage bucket/policy |
| `202604270003_admin_access_policies.sql` | admin_users, 관리자 판별 함수, 관리자 RLS/Storage read |
| `202604270005_simplify_application_submissions.sql` | 신청 개별 컬럼·인덱스와 공개/관리 권한 확장 |
| `202604270006_drop_unused_admin_views.sql` | 과거 관리자 View/별도 match 구조 정리 |
| `202604270007_update_application_content.sql` | 신청 관련 운영 콘텐츠/일정 데이터 보정 |
| `202605050001_clear_one_to_one_preferred_date.sql` | 1:1 신청의 불필요한 preferred_date 정리 |
| `202605070001_drop_reapplication_fields.sql` | 재신청 관련 legacy 컬럼 정리 |
| `202605070002_remove_review_status_and_limit_matching_status.sql` | legacy review 상태 제거와 1:1 matching 상태 정리 |
| `202605080001_review_submissions.sql` | 후기 table/View/RLS/관리자 조회 기반 |
| `202605080002_update_review_invite_kakao_id.sql` | 후기 초대용 Kakao ID 컬럼/데이터 보정 |
| `202605120001_dates_event_participants_selection.sql` | dates, 참가자, 선정 상태, public Views, retention 함수/cron |
| `202606050001_comfyui_ai_character_photos.sql` | AI 캐릭터 파일 metadata와 관리자 Storage write |
| `202607230001_set_august_rotation_dates.sql` | 8월 로테이션 일정 seed/update |
| `202608070001_set_august_16_rotation_date.sql` | 8월 16일 일정 보정 |
| `202608100001_set_august_23_rotation_date.sql` | 8월 23일 일정 및 공개 날짜 정책 보정 |
| `202611300001_disable_applications.sql` | site setting과 신청/Storage RESTRICTIVE 차단 정책 |

데이터 update/drop을 포함한 migration도 있으므로 운영 이력에 기록이 없다는 이유로 일괄 재실행하면 안 된다.

### 페이지별 스크립트 의존성

```text
index.html
  CDN Supabase → site/supabase/application config → landing DOM
  → supabase client → content/application services
  → landing/application renderers → main.js

review.html
  CDN Supabase → supabase/review config → supabase client
  → review service → review renderer → inline bootstrap

admin.html
  CDN Supabase → supabase/comfyui config → supabase client → admin.js

review-admin.html
  CDN Supabase → supabase config → supabase client → review-admin.js
```

스크립트 순서 자체는 현재 HTML에서 맞지만, import/export가 없어 파일 단독 테스트와 의존성 검증이 어렵다.

## 4. 프론트엔드 분석

### HTML

확인된 장점:

- 모든 문서가 `lang="ko"`를 사용한다.
- `main`, `header`, `section`, `footer`, 제목 계층과 실제 `button`을 대체로 적절히 사용한다.
- 관리자 로그인 input은 label로 감싸고 autocomplete를 지정한다.
- 삭제된 초록색 로고의 현재 HTML 참조는 없다.

개선점:

| 심각도 | 위치 | 현재 방식과 문제 | 권장 방향 / 영향 / 위험 / 검증 |
|---|---|---|---|
| Medium | 두 동적 폼 renderer | 입력 묶음을 `<form>`이 아닌 section/div와 `type=button`으로 구성한다. Enter 제출, 브라우저 기본 유효성 검사, submit 의미가 약하다. 오류 문구도 live region과 오류 input 연결이 없다. | 실제 `<form>`과 submit 이벤트를 사용하고 `aria-live`, `aria-describedby`, 실패 필드 focus를 추가한다. UI 동작 회귀 위험이 있어 키보드/스크린리더 테스트가 필요하다. 데이터 호환성 영향은 없다. |
| Low (구조화 단계에서 해결) | `review.html` | 감사 당시 inline DOMContentLoaded bootstrap이었다. | `src/js/pages/review-page.js`로 이동해 page 진입 패턴을 통일했다. 브라우저 smoke test는 계속 필요하다. |
| Low | 네 HTML | 공통 head/CDN/config 로딩과 관리자 로그인 마크업이 중복된다. 정적 사이트라 무리한 템플릿 도입은 이득이 작다. | 작은 include 빌드 도구를 바로 도입하지 말고 공통 변경 체크리스트부터 둔다. Cloudflare 무빌드 호환성을 유지한다. |

### CSS

확인된 장점:

- 공개 화면은 `tokens.css`의 색상·그림자·border 변수를 공유한다.
- 공개 화면은 mobile-first이며 700px breakpoint, 관리자 화면은 760/1100px 대응이 있다.
- `!important`는 관리자 `[hidden]` 보장 1곳뿐이라 남용은 아니다.

개선점:

| 심각도 | 위치 | 현재 방식과 문제 | 권장 방향 / 영향 / 위험 / 검증 |
|---|---|---|---|
| Medium | `src/styles/admin.css` | 1,200줄 이상 한 파일에 두 관리자 페이지, desktop/mobile, 상태 색상이 섞여 있고 색상 리터럴이 반복된다. 같은 상태 스타일이 breakpoint 내부에서 재정의된다. | `admin-base`, `admin-components`, `admin-responsive` 정도의 큰 책임 단위로만 분리하고 상태 색상을 변수화한다. 스크린샷 비교와 420/760/1100px 경계 검증이 필요하다. |
| Low | 공개 CSS 전반 | 토큰을 쓰면서도 오류/카카오/일부 텍스트 색상은 리터럴이다. 이름이 `--coral`인데 실제 teal 계열인 등 의미와 값이 어긋난다. | 시각 변경 없이 semantic token 별칭부터 추가한다. 기존 변수 즉시 삭제는 하지 않는다. |
| Low | 전체 CSS | 동적 class가 많아 단순 정적 검색으로 미사용 여부를 확정할 수 없다. 자동 CSS coverage가 없다. | 실제 네 페이지의 desktop/mobile coverage를 수집한 뒤에만 제거한다. 이번 감사에서는 class를 삭제하지 않았다. |

### JavaScript

확인된 장점:

- 공개 폼은 대부분 `textContent`와 DOM API를 사용한다.
- 관리자 template HTML은 확인한 모든 데이터 삽입 지점에서 `escapeHtml`을 거친다.
- 신청 상태 조회 실패는 `false`로 닫히는 fail-closed 동작이다.
- 일반 사용자에게 service-role key를 노출하지 않으며 브라우저 key는 publishable key이다.

개선점:

| 심각도 | 위치 | 현재 방식과 문제 | 권장 방향 / 영향 / 위험 / 검증 |
|---|---|---|---|
| High | `review-form-service.js` | 공개 참가자 View에서 이름·카카오 ID를 받아 브라우저 상태와 후기 payload/개별 컬럼에 복제한다. 개인정보 노출과 위변조 문제가 DB 정책과 결합되어 있다. | 공개 View는 opaque participant id/번호/성별 최소 정보만 제공하고, 연락처 결합은 SECURITY INVOKER 또는 서버 RPC에서 검증한다. 후기/관리자 회귀 테스트가 필요하다. |
| High | `application-form-service.js:17-73` | 파일 업로드 후 날짜 조회/DB INSERT가 실패하면 업로드 파일을 정리하지 않아 고아 개인정보가 남는다. | 서버 원자 트랜잭션이 불가능한 Storage 특성을 고려해 임시 prefix+완료 RPC 또는 실패 시 보상 삭제를 설계한다. 먼저 cleanup job과 관측을 추가하고 기존 객체는 건드리지 않는다. |
| Medium | `supabase-client.js:16-27` | 호출마다 새 client를 생성한다. 한 페이지에서 Auth listener/storage/session이 중복될 수 있고 테스트하기 어렵다. | 페이지별 singleton client를 반환하되 기존 config와 API는 유지한다. 로그인/로그아웃/토큰 갱신 회귀를 검증한다. |
| Medium | `src/js/pages/application-admin-page.js`, `review-admin-page.js` | 인증 확인, 로그인/로그아웃, 필터/정렬, 테이블/모바일 렌더링이 중복되고 파일이 각각 약 1,400/650줄이다. | `admin-auth`, `admin-data`, 페이지별 feature/controller로 3~5개 책임 단위만 분리한다. 지나친 유틸 분할은 피한다. |
| Medium | `review-form-service.js:9-11` | Supabase 비활성 시 전체 후기 payload를 console에 출력한다. 운영 중 설정 오류가 나면 개인정보가 브라우저 로그에 남는다. | payload 로깅을 제거하고 비식별 오류 코드만 기록한다. |
| Medium | `campus-content-service.js` | 운영 DB에 없는 `landing_content`, `landing_links`를 매 랜딩 진입마다 조회한 뒤 실패 fallback한다. 불필요한 요청·경고이며 두 요청 중 하나만 실패해도 둘 다 버린다. | 기능을 실제로 도입할 때까지 원격 조회 feature flag를 끄거나 테이블별 `Promise.allSettled`로 정적 fallback을 분리한다. |
| Medium | `render-quick-links.js:39` | 향후 DB 링크가 활성화되면 URL scheme allowlist 없이 `href`에 대입한다. 콘텐츠 쓰기 권한 탈취 시 `javascript:` 링크가 가능하다. 현재 운영 콘텐츠 테이블은 없어 잠재 위험이다. | `https:`, 필요한 `http:`/동일-origin hash만 허용하는 URL parser를 둔다. |
| Medium | config + services | 프로그램명, 날짜 text, 상태 문자열, 테이블/View 이름이 여러 파일에 하드코딩되어 오타가 런타임까지 드러나지 않는다. | 작은 상수 레지스트리와 JSDoc 타입을 도입한다. 프레임워크/TypeScript 전환은 별도 제안으로만 둔다. |
| Low | 공개 renderer | catch에서 사용자에게 모두 동일 메시지를 주고 재시도/오프라인/정책 차단을 구분하지 않는다. | 내부 오류 코드와 사용자 메시지를 분리하고 PII 없는 structured logging을 준비한다. |

## 5. 미사용·레거시·중복 판정

- **확인된 미참조 파일**: 루트의 해시 이름 SVG. 어떤 HTML/CSS/JS에서도 참조하지 않는다. 삭제는 이번 범위 밖이므로 유지했다.
- **조건부 레거시**: `landing_content`, `landing_links` 접근 계층. 운영 스키마에는 두 테이블이 없어서 항상 정적 fallback이 실사용 경로다.
- **중복 데이터 생성**: 신청 서비스가 `name/applicant_name`, `phone/applicant_phone`, 개별 컬럼과 `payload`를 동시에 기록한다. 후기 역시 choice text/id/이름/닉네임/카카오 ID/payload를 중복 기록한다.
- **중복 UI 로직**: 두 관리자 JS의 auth, filter, sort, escape, responsive card가 유사하다.
- **임시/내부 파일**: `supabase/.temp/*`와 루트 업무 문서는 런타임에 필요 없다. `.gitignore`가 비어 있어 현재 추적되고 있다.
- **확정하지 못한 미사용 CSS**: 동적 class 때문에 브라우저 coverage 없이 제거 대상으로 확정하지 않았다.

## 6. 운영·유지보수 문제

| 심각도 | 문제 | 영향과 권장 방향 |
|---|---|---|
| High | 로컬 SQL 16개가 있으나 운영 Supabase migration history는 0개다. | 신규 환경 재현과 drift 판단이 불가능하다. 운영 schema-only dump를 기준선으로 만들고 기존 SQL을 재실행하지 말고 `supabase migration repair` 계획을 별도 검증 환경에서 세운다. |
| High | 테스트, linter, formatter, CI, 빌드 검증 스크립트가 없다. | 보안 정책/동적 폼/관리자 계산의 회귀를 잡지 못한다. 무빌드 배포는 유지하면서 Vitest가 아닌 최소 브라우저 E2E 또는 Node DOM 테스트 도입을 검토한다. 라이브러리는 Phase 5 승인 후 추가한다. |
| Medium | Supabase CDN이 `@2` floating version이며 SRI/CSP가 없다. | 공급망/호환성 변화가 무배포로 반영될 수 있다. 정확 버전을 고정하고 CSP/보안 헤더를 Cloudflare preview에서 검증한다. |
| Medium | `.gitignore`가 비어 있고 CLI `.temp`가 Git 추적 상태다. | 환경 메타데이터가 저장소/배포 산출물에 섞인다. 파일 내용에 비밀번호 URI는 확인되지 않았지만 추적 제거와 배포 allowlist가 필요하다. |
| Medium | 배포 manifest가 없다. | **추정**: Cloudflare Pages output이 저장소 루트라면 Markdown과 `.temp`도 URL로 배포될 수 있다. 실제 Pages build/output 설정을 확인해야 한다. |
| Low | README 디렉터리 구조와 실제 파일이 어긋난다. | 신규 관리자/후기/config/migration이 문서 트리에 빠져 있다. Phase 5에서 실제 구조를 생성해 문서화한다. |

## 7. 검증 상태

실행한 검증:

- `git rev-parse --short HEAD`: `adb0691`
- 시작 시 `git status --short`: clean
- Git 추적 파일, 문자열 참조, HTML script 순서, DOM sink, Supabase 호출, SQL DDL 정적 검색
- 운영 Supabase table/column/constraint/index/policy/grant/function/view/bucket metadata 읽기
- 운영 행 내용은 조회하지 않았고 table count 메타데이터 외 개인정보를 열람하지 않았다.

실행하지 못했거나 의도적으로 하지 않은 검증:

- 실제 Cloudflare Pages URL의 desktop/mobile 브라우저 및 접근성 자동 테스트
- 실제 로그인/신청/후기 제출(데이터 변경이므로 미실행)
- Cloudflare/GitHub/Supabase 조직 구성원 및 탈퇴 팀원 접근 권한
- 브라우저 CSS coverage, Lighthouse, 부하/경쟁 조건 테스트
- 운영 데이터 중복률·무결성 분포 조회

보안 상세는 [SECURITY_AUDIT.md](SECURITY_AUDIT.md), DB 구조는 [DATABASE_DESIGN.md](DATABASE_DESIGN.md), 실행 순서는 [REFACTORING_PLAN.md](REFACTORING_PLAN.md)를 따른다.
