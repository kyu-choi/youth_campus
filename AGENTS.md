# 청춘캠퍼스 개발 지침

## 프로젝트 개요

청춘캠퍼스는 대학생 대상 소개팅 프로그램의 공개 안내, 신청, 행사 참가자 관리, 후기와 매칭 운영을 지원하는 정적 웹 애플리케이션이다. 실제 운영 데이터가 있는 서비스이므로 기능 보존, 개인정보 보호, 기존 데이터 호환성을 최우선으로 한다.

기술 스택은 HTML, CSS, Vanilla JavaScript, Supabase PostgreSQL/Auth/Storage, Cloudflare Pages다. 별도 승인 없이 React, Next.js 같은 프레임워크나 새로운 런타임·라이브러리를 도입하지 않는다.

## 작업 시작 규칙

1. 이 파일과 변경 대상 파일을 먼저 읽는다.
2. 작업 범위에 맞는 문서만 추가로 읽는다.
   - 기획·정책: `docs/PROJECT_GUIDELINES.md`
   - 구조·의존성·배포: `docs/SYSTEM_ARCHITECTURE.md`
   - DB·RLS·Auth·Storage: `docs/DATABASE_DESIGN.md`, `docs/SECURITY_AUDIT.md`
   - 우선순위·단계: `docs/REFACTORING_PLAN.md`
   - 과거 조사 근거: `docs/PROJECT_AUDIT.md`
3. 문서와 구현이 다르면 구현과 운영 메타데이터를 현재 사실로 기록하고, 문서를 함께 수정한다. 확정되지 않은 운영 정책은 `TBD` 또는 `결정 필요`로 둔다.
4. 관련 없는 파일을 전부 읽거나 대규모 정리부터 시작하지 않는다.

## 현재 Repository 구조

- `public/`: Cloudflare Pages의 유일한 정적 배포 대상
- `public/*.html`: 공개 페이지 진입점
- `public/src/assets/`: 배포 이미지 자산
- `public/src/styles/`: 공개/관리자 CSS
- `public/src/js/config/`: 정적 콘텐츠와 외부 서비스·폼 설정
- `public/src/js/dom/`: DOM 참조 수집
- `public/src/js/services/`: 데이터 조회, 제출, Storage orchestration
- `public/src/js/ui/`: DOM 생성과 화면 렌더링
- `public/src/js/pages/`: 페이지 bootstrap/controller 진입점
- `supabase/migrations/`: 적용 순서를 가진 SQL 이력. 운영 이력과 drift가 있으므로 일괄 재실행 금지
- `docs/`: 현재 설계와 감사 기록
- `docs/archive/`: 현재 기준이 아닌 과거 요구·참고 문서

Cloudflare Pages의 Build output directory는 `public`, Production branch는 `main`을 사용한다. 원격 설정 변경은 repository 변경과 별도 승인·Preview 검증 후 수행한다.

## 계층별 책임과 의존성

의존 방향은 `pages → ui/services → core 또는 config`를 기본으로 한다.

- Page: bootstrap, 화면 단위 이벤트 연결, feature 조합
- UI: DOM 렌더링과 사용자 피드백. Supabase를 직접 호출하지 않는다.
- Service: 사용 사례, 입력 mapping, 비동기 흐름과 오류 변환
- Data access/API(향후): Supabase table/view/RPC/Storage 호출만 담당
- Config: 값과 선언적 form schema. 비즈니스 동작을 넣지 않는다.
- Core/Utils(필요할 때만): 상태 상수, 순수 validator/formatter. 범용성이 확인되기 전 파일을 만들지 않는다.

전역 공개 API는 기존 `window.CheongchunCampus` 아래에 둔다. 새 전역 변수는 만들지 않고, 같은 이름을 여러 파일에서 정의하지 않는다. 순환 의존성과 HTML script 순서에 대한 암묵적 의존을 추가하지 않는다.

## 네이밍과 JavaScript 규칙

- 파일명: 소문자 kebab-case. 페이지 진입점은 `*-page.js`, service는 `*-service.js`, renderer는 `render-*.js`.
- 함수/변수: camelCase, 상수: 의미가 분명한 경우 UPPER_SNAKE_CASE, boolean은 `is/has/can/should` 접두어 사용.
- 함수는 한 책임을 갖고 DOM, network, business rule을 한 함수에 함께 누적하지 않는다.
- 사용자 입력과 API 응답을 신뢰하지 않는다. UI 검증은 편의 기능이며 보안 검증은 DB/RPC/서버에서 수행한다.
- DOM 텍스트는 `textContent`를 기본으로 한다. `innerHTML`이 필요하면 모든 외부 값을 escape하고 URL은 허용 scheme을 검증한다.
- 비동기 호출은 실패 상태를 처리하고 개인정보 payload를 console에 기록하지 않는다.
- Supabase client는 페이지별 singleton을 목표로 한다. service-role/secret key를 브라우저 코드에 넣지 않는다.
- 현재 무빌드 script 방식에서는 module import를 부분 도입하지 않는다. 전환은 별도 계획으로 일괄 검증한다.

## HTML/CSS 규칙

- semantic HTML, 실제 `button`/`form`/label을 사용하고 키보드와 screen reader 상태를 제공한다.
- 동적 오류는 사용자가 이해할 수 있게 표시하고 필요한 경우 `aria-live`, `aria-describedby`, focus 이동을 적용한다.
- 모바일 우선으로 작성하고 최소 360px, 420px, 768px, 1440px viewport를 확인한다.
- 공개 디자인 token은 `tokens.css`를 우선 사용한다. 임의 색상·간격을 반복 추가하지 않는다.
- selector 특이도와 `!important`를 늘려 충돌을 덮지 않는다.
- 탈퇴 팀원의 기존 초록색 로고를 복원, 변형, 색상 변경하여 재사용하지 않는다. 새 이미지 로고도 요청 없이 제작하지 않는다.

## Supabase와 개인정보 규칙

- 환경 식별: PROD=`zvyjsibehrbpcmeztkln`(기본 메타데이터 읽기 전용), DEV=`byxpuzwamddaemzdquwu`(`youth-campus-dev`). 모든 MCP 호출에 대상을 명시하고 원격 쓰기 전 `get_project`로 승인된 대상을 재확인한다. 기본 쓰기 대상은 DEV이며, Production 쓰기는 사용자의 명시적 운영 승인 범위에서만 허용한다. 승인된 ref와 다르면 즉시 중단한다.
- DEV도 SQL 적용, Auth 계정·합성 데이터·파일 생성은 사용자 사전 승인 후 실행한다. 실행 플래그는 승인 자체가 아니다. 운영 행/파일/계정·migration history를 DEV에 복사하지 않는다.
- 현재 DEV baseline/Phase 1-1은 승인 후 적용된 상태다. baseline을 재실행하거나 기존 DEV를 reset하지 않는다. 통합 테스트는 `--cleanup-transient`로 해당 실행의 계정·allowlist·파일만 정리하고 실행 ID로 구분한 합성 DB fixture를 유지한다. 최신 결과는 `docs/PHASE1_1_ACCESS_PRIVACY.md`를 따른다.
- 재현 SQL과 도구는 `supabase/development/`를 사용한다. `supabase/tests/phase1-1-baseline.sql`의 Auth/Storage stub을 실제 Supabase에 적용하지 않는다. platform `auth`/`storage`/role과 기존 자동 RLS 함수는 덮어쓰지 않는다.
- 개발 프런트는 `.cache/youth-campus-dev/public/` 복사본만 사용한다. 운영 `public/src/js/config/supabase-config.js`를 DEV로 바꾸지 않는다. DEV 서버 secret/DB 비밀번호를 채팅, 브라우저, Git, 로그에 남기지 않고 로컬 환경 변수/숨김 입력으로만 받는다.

- 운영 DB 변경은 명시적 요청과 승인 없이는 하지 않는다. 분석 시 schema, policy, grant, function, View, index 같은 읽기 전용 메타데이터만 조회한다.
- 실제 이름, 연락처, 카카오 ID, 사진, 신청 payload와 비밀번호를 조회·로그·문서화하지 않는다.
- exposed schema table은 RLS와 최소 grant를 함께 설계한다. `TO authenticated`만으로 권한 부여가 끝났다고 보지 않는다.
- View는 기본적으로 RLS를 우회할 수 있으므로 `security_invoker` 또는 공개 권한 철회를 검토한다.
- SECURITY DEFINER는 마지막 수단이며 고정 search_path, 내부 authorization, PUBLIC EXECUTE 철회를 요구한다.
- RLS UPDATE에는 `USING`과 `WITH CHECK`를 함께 검토한다. permissive 정책은 OR, restrictive 정책은 AND라는 조합을 확인한다.
- Storage는 bucket scope, MIME/size, object ownership, DB metadata와 lifecycle을 함께 검토한다.
- `site_settings.application_open=false`와 신청 중단 RESTRICTIVE 정책을 보안 개선이 검증되기 전까지 유지한다.
- 기존 신청자·후기·참가자·Storage 데이터를 삭제하거나 rewrite하지 않는다.
- migration은 새 파일로 forward-only 작성하고 기존 migration 의미를 수정하지 않는다. 운영 migration history가 비어 있으므로 기존 SQL 일괄 실행을 금지한다.

## 기능 보존 원칙

- 홈페이지 공개 상태, 관리자 기능, 후기와 매칭 기능을 보존한다.
- 신청 중단 중에는 UI, 직접 Data API, Storage 우회 신청이 계속 차단되어야 한다.
- 요청과 무관한 디자인, 인증, 결제, 운영 데이터, Cloudflare 설정을 변경하지 않는다.
- 리팩토링은 작은 단계로 수행하고 기존 전역 API나 데이터 contract에는 adapter를 둔다.

## 테스트와 검증

변경 범위에 맞춰 다음을 수행하고 실행하지 못한 항목은 그대로 보고한다.

- 모든 변경: `git diff --check`, `git status --short`, 참조 경로 검색
- HTML/경로: `public/`을 document root로 한 로컬 HTTP 서버에서 네 진입점과 정적 asset의 200 응답 확인
- JavaScript: script load 순서, console syntax/runtime error, 공개/관리자 주요 흐름 smoke test
- UI/CSS: desktop/mobile layout와 키보드 접근 확인
- Supabase: role별 anon/authenticated/admin contract, advisor, migration diff를 격리 환경에서 검증
- 신청 관련: 버튼 닫힘, 직접 hash, table INSERT, Storage upload 차단을 모두 확인
- 문서: Mermaid/code fence, 상대 링크, 구현과 파일 경로 일치 확인

## 문서 업데이트

- 기획·운영 정책 변경: `docs/PROJECT_GUIDELINES.md`
- 디렉터리·계층·진입점·배포 변경: `docs/SYSTEM_ARCHITECTURE.md`
- table/RLS/Auth/Storage/migration 변경: `docs/DATABASE_DESIGN.md`
- 새 위험과 우선순위 변경: `docs/SECURITY_AUDIT.md`, `docs/REFACTORING_PLAN.md`
- README에는 실행과 진입 문서만 간결하게 유지하고 상세 설계를 복제하지 않는다.

## Git과 Cloudflare 규칙

- 사용자가 명시하지 않으면 commit, push, force push, history rewrite를 하지 않는다.
- 기존 사용자 변경을 덮거나 reset하지 않는다. 파일 이동은 참조를 동시에 갱신한다.
- 비밀, `.env`, Supabase CLI `.temp`, dump, 개인정보 export를 Git에 추가하지 않는다.
- Cloudflare Pages의 repository 기준 output은 `public`이다. Dashboard의 Build output directory와 Production branch가 각각 `public`, `main`인지 Preview에서 확인한다.
- Cloudflare 설정, redirect, header, Auth redirect URL은 명시적 승인 없이 변경하지 않는다.
