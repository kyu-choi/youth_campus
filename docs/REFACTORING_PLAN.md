# 청춘캠퍼스 단계별 리팩토링 계획

> 2026-12-01 사용자 작업명 **Phase 1-1(데이터베이스 접근 권한 및 개인정보 보호)** 결과는 [별도 보고서](PHASE1_1_ACCESS_PRIVACY.md)에 정리했다. 권한 축소/공개 projection/신청 column allowlist를 DEV에서 검증한 뒤 Production DB에 적용하고 postflight·Advisor ERROR 0을 확인했다. 프런트 배포·실제 확인 결과는 최신 보고서를 따르며 아래 계획 전체를 완료한 것은 아니다.

## 1. 원칙과 변경 금지선

- 현재 HTML/CSS/Vanilla JavaScript와 Cloudflare Pages 무빌드 호환성을 우선 유지한다.
- React/Next.js/TypeScript 전환은 별도 의사결정 자료로만 제안하고 이 계획의 선행 조건으로 삼지 않는다.
- `application_open=false`와 신청 중단 RESTRICTIVE 정책은 신청 재개 승인 전까지 유지한다.
- 기존 신청자·후기·참가자·파일을 삭제하거나 의미를 바꾸지 않는다.
- 삭제된 초록색 로고를 복원·변형·대체 이미지로 재사용하지 않는다.
- DB는 expand/backfill/dual-write/validate/cutover 순서로 변경한다. 기존 컬럼 삭제는 별도 프로젝트로 미룬다.
- 각 Phase는 독립 배포·rollback 가능한 작은 변경으로 나누고, 다음 Phase가 앞선 검증을 강제하지 않도록 한다.

## 2. 우선순위 분류

| ID | 심각도 | 위치 | 현재 방식 / 문제 | 권장 방향 | 영향·호환성·위험 | 검증 |
|---|---|---|---|---|---|---|
| P1-1 | Critical | `event_participant_public`, 후기 service | 익명 View가 실명·카카오 ID를 반환하고 definer 권한으로 base RLS를 우회 | 최소 필드 View/RPC + 공개 grant 재설계 | 후기 enrichment 변경 필요, 기존 행 보존; 현장 UX 회귀 위험 | anon field/row contract, 정상 후기, 관리자 조회 |
| P1-2 | Critical | `review_submissions` policy/API | `WITH CHECK(true)`로 신원·날짜·선택·동의를 직접 위조 가능 | 검증 RPC/Edge Function, table INSERT revoke, 중복/rate limit | 프런트 제출 endpoint만 교체; 익명 참가자 인증 설계 필요 | tamper matrix와 정상 행사 flow |
| P1-3 | Critical | `delete_expired_rejected_submissions` | 익명 실행 가능한 SECURITY DEFINER DELETE | maintenance role만 EXECUTE, lifecycle job 재설계 | 데이터 구조 영향 없음; cron 실행자 누락 위험 | anon deny, cron success, dry-run count |
| P1-4 | High | public grants/RLS | 많은 table에 ALL 수준 grant; 정책 실수 피해 확대 | 역할·객체·operation별 최소 권한 migration | 관리자 기능 권한 누락 위험 | anon/auth/admin/service contract test |
| P1-5 | High | 신청 public INSERT | 재개 시 관리자 전용 컬럼까지 직접 입력 가능 | 공개 입력 RPC 또는 column allowlist | 현재 중단 유지; 재개 전 필수 | open false/true + privileged field 거부 |
| P1-6 | High | Storage/retention | MIME 제한, orphan cleanup, 행사 후 3개월 삭제 부재 | MIME/magic-byte, file registry/lifecycle, 보상 처리 | 기존 유형 조사 필요; 오탐 삭제가 최대 위험 | 합성 파일/lifecycle/orphan test |
| P1-7 | High | 외부 계정 | 탈퇴 팀원 접근권한 미검증 | GitHub/Cloudflare/Supabase access review와 token rotate | 소유자 작업; 배포 credential 갱신 장애 위험 | 멤버/키 inventory와 새 배포 |
| P2-1 | High | application upload flow | Storage 후 DB 실패 시 고아 파일 | 임시 업로드/완료 RPC 또는 보상 삭제 | 기존 파일 보존; race/재시도 고려 | 단계별 실패 주입 |
| P2-2 | Medium | `public/src/js/pages/`의 두 admin page | 거대 controller와 인증/필터/렌더 중복 | 책임 단위 module 분리 | 화면 동작 동일; load order 위험 | 관리자 회귀 E2E |
| P2-3 | Medium | Supabase client | 호출마다 client 생성 | singleton factory와 dependency injection seam | API 유지; Auth session 회귀 가능 | 로그인/갱신/로그아웃 |
| P2-4 | Medium | config/services | 상태·프로그램·table 이름 하드코딩 | 상수 registry + JSDoc schema | 데이터 값 변경 없음; 철자 매핑 위험 | fixture 기반 mapping test |
| P2-5 | Medium | landing content service | 존재하지 않는 두 table을 항상 조회 | feature flag 또는 table별 fallback | 랜딩 결과 유지 | offline/missing/partial response |
| P3-1 | Medium | 동적 폼 HTML | form semantics, keyboard submit, live error 부족 | 실제 form/fieldset/legend/error linkage | 데이터 영향 없음; 키보드 흐름 변경 | axe + keyboard/mobile |
| P3-2 | Medium | admin.css | 1,200줄 이상과 색상/상태 중복 | 큰 책임 단위 분리, token 별칭 | 시각 변경 금지; cascade 위험 | screenshot diff 4 viewport |
| P4-1 | High | migration history | 로컬 16개 vs 운영 history 0 | schema baseline/drift ledger/repair plan | 기존 SQL 재실행 금지 | 새 branch 재현 + diff zero |
| P4-2 | Medium | 신청/후기 schema | legacy·JSONB·개별 컬럼 중복 | canonical/source-of-truth, schema version, dual-write | 기존 컬럼 유지; 불일치 처리 규칙 필요 | count-only reconciliation |
| P4-3 | Medium | dates/reviews/matches | text 날짜, fixed choices, self match | shadow date, review_choices, matches 목표 모델 | expand only; backfill 비용/lock 위험 | NOT VALID/validate, 결과 비교 |
| P5-1 | High | 저장소 전체 | CI/test/lint 없음 | 최소 contract/E2E/static checks | 라이브러리 추가는 승인 후; CI 시간 | PR에서 반복 재현 |
| P5-2 | Medium | Cloudflare/HTML | floating CDN, CSP/headers 없음 | 버전 고정, security headers, preview rollout | CSP가 Supabase/Kakao/이미지를 막을 위험 | report-only 후 enforce |

## 3. Phase 1 — 보안 및 개인정보 보호

### 1.1 기준선과 비파괴 검증

1. production schema-only dump, policies, grants, function ACL, View definitions, bucket config를 암호화된 내부 artifact로 보존한다.
2. `application_open=false`, 두 application RESTRICTIVE 정책, 두 Storage RESTRICTIVE 정책을 자동 assertion으로 만든다.
3. anon/authenticated/admin/service role별 허용 operation 표를 작성한다.
4. Supabase branch 또는 격리 project에 운영 schema만 재현한다. 실제 개인정보는 복사하지 않는다.

완료 기준: 운영 변경 없이 baseline diff와 role contract test가 반복 실행된다.

### 1.2 즉시 권한 축소

1. `delete_expired_rejected_submissions`, `rls_auto_enable`의 PUBLIC/anon/authenticated EXECUTE를 철회하는 migration을 작성한다.
2. cron job owner/실행 role을 확인해 service-only 경로를 보장한다.
3. public table/View grants를 최소화하되 먼저 현재 네 페이지의 query 목록과 매칭한다.
4. `site_settings`는 현재처럼 anon/authenticated SELECT만, `application_open` 행만 보이도록 유지한다.

완료 기준: 일반 사용자는 함수 실행/설정 변경/관리 table mutation이 불가능하고 관리자 기능은 동일하다.

### 1.3 후기 개인정보 노출과 위변조 차단

1. 공개 participant contract에서 name/kakao_id/submission_id를 제거한다.
2. 참가자 본인 확인 방법을 결정한다: 행사별 1회 토큰을 우선 검토하고, 단순 이름/번호 조합은 사용하지 않는다.
3. 후기 생성 RPC/Edge Function에서 행사/참가자/선택/동의/중복을 검증한다.
4. 공개 `review_submissions` INSERT와 definer View grant를 철회한다.
5. 관리자 후기 화면이 최소 공개 데이터와 무관하게 기존 데이터를 조회하도록 유지한다.

완료 기준: 익명 사용자가 참가자 연락처를 열람하거나 다른 참가자를 사칭할 수 없고 정상 후기 UX가 유지된다.

### 1.4 신청 재개 전 보안 게이트

1. 공개 application INSERT를 RPC/Edge Function 또는 column-level grant로 제한한다.
2. 관리자 상태 컬럼과 file metadata는 서버만 생성하도록 한다.
3. file MIME/size/magic-byte allowlist와 rate limit을 적용한다.
4. open=false/true 경쟁 조건과 부분 업로드 실패를 검증한다.

완료 기준: 보안 테스트가 통과하기 전에는 `application_open=true` 변경 절차를 문서상 금지한다.

### 1.5 개인정보 lifecycle와 조직 접근

1. 신청/후기/참가자/파일별 수집 목적, 보존 기준일, 기간, 삭제/익명화, legal hold 표를 확정한다.
2. DB와 Storage를 함께 다루는 idempotent lifecycle job과 감사 로그를 설계한다.
3. GitHub/Cloudflare/Supabase/Kakao/Instagram에서 탈퇴 팀원과 불필요 계정·token·deploy key를 철회한다.
4. Cloudflare 실제 URL에서 `.temp`, SQL, Markdown, 내부 문서가 노출되는지 검사한다.

완료 기준: 고지와 구현이 일치하고 access review 증적이 남는다.

## 4. Phase 2 — JavaScript 구조 및 비즈니스 로직 개선

### 2.1 테스트 seam부터 만들기

- Supabase client singleton을 도입하고 service 함수가 client를 인자로 받을 수 있게 하되 기존 전역 API를 adapter로 유지한다.
- DOM renderer와 데이터 service 간 입력/출력 계약을 JSDoc typedef로 정의한다.
- 상태/프로그램/필드/table 이름을 단일 상수 모듈로 모은다.

### 2.2 신청/후기 service 분리

- `application-form-service`: validation mapping, availability, date lookup, upload orchestration, submit gateway로 분리한다.
- `review-form-service`: public option load와 private identity resolution을 분리한다.
- 파일 업로드는 실패 시 보상 처리하고 재시도에 idempotency key를 사용한다.
- catch에서 PII payload를 console에 남기지 않고 사용자용 메시지와 내부 코드만 분리한다.

### 2.3 관리자 controller 분리

- 공통 `admin-auth`와 작은 table/filter helper를 추출한다.
- 신청 관리의 data mapper, filters, list/detail renderer, file/ComfyUI, matching command를 분리한다.
- 후기 관리의 mapper, vote calculation, mutual matching, renderer를 분리한다.
- 한 함수가 DOM+network+business rule을 동시에 담당하지 않도록 하되 파일 수를 과도하게 늘리지 않는다.

검증: 기존 fixture로 정렬/필터/통계/상호 선택 결과가 byte-equivalent인지 비교하고 관리자 브라우저 smoke test를 수행한다.

## 5. Phase 3 — HTML 및 CSS 구조 개선

### 3.1 접근성/시맨틱

- 동적 신청/후기 UI를 `<form>`과 submit event로 전환한다.
- choice group에 fieldset/legend, 오류에 `aria-live`와 input 연결, 진행 단계와 로딩 상태에 적절한 aria를 추가한다.
- 키보드 focus를 새 단계 제목 또는 첫 오류로 이동하고 reduced-motion을 존중한다.
- 관리자 표 caption/sort 상태(`aria-sort`)와 mobile card 이름을 보완한다.

### 3.2 CSS

- 시각 결과를 먼저 screenshot baseline으로 고정한다.
- admin.css를 base/components/responsive 정도로만 분리한다.
- 반복 상태 색상을 semantic token으로 만들고 기존 token은 alias로 유지한다.
- 브라우저 coverage 없이 selector를 삭제하지 않는다.

검증 viewport: 360×800, 420×900, 768×1024, 1440×900. 랜딩/신청닫힘/정보/후기/두 관리자 로그인과 데이터 화면을 확인한다.

## 6. Phase 4 — 데이터베이스 설계 및 마이그레이션 계획

### 4.1 migration drift 복구

1. 운영 schema-only와 로컬 migration 결과를 비교한다.
2. 각 객체를 aligned/manual drift/missing/obsolete로 분류한다.
3. 기존 timestamp SQL을 production에 재실행하지 않고 baseline+forward migration을 만든다.
4. 빈 Supabase migration history를 repair할 방법은 branch에서 완전 재현 후 결정한다.

### 4.2 무중단 expand

- `admin_users.user_id`, date typed shadow, payload schema version, retention metadata 같은 nullable 컬럼부터 추가한다.
- FK index는 query plan과 lock 시간을 확인해 추가한다.
- CHECK/FK는 가능한 `NOT VALID`로 추가하고 별도 validate한다.
- review choices, matches, file assets 같은 목표 테이블은 별도 승인 후 생성하며 기존 컬럼을 유지한다.

### 4.3 backfill과 cutover

- 값은 출력하지 않는 count-only audit로 불일치 정책을 정한다.
- 작은 batch, checkpoint, 재실행 가능한 backfill을 사용한다.
- dual-write 후 관리자 통계/매칭 결과를 구·신 구조에서 비교한다.
- read cutover 후에도 최소 한 운영 주기 동안 legacy를 보존한다.

완료 기준: 데이터 손실 0, 관계 불일치 0, 기존 API contract 유지, rollback 또는 forward-fix runbook 존재.

## 7. Phase 5 — 테스트, 문서화 및 배포 준비

### 자동 검증

- SQL: schema/policy/grant snapshot, role contract, migration idempotency/branch reset
- JS unit: mapper, validator, filter/sort, matching/vote, URL allowlist
- integration: 신청 open false/true, 후기 valid/tampered, upload partial failure, admin auth
- E2E: 네 페이지 desktop/mobile, keyboard, console error, direct URL/hash
- security: dependency pin, secret scan, CSP report, Supabase advisors

### 배포 절차

1. Cloudflare Preview에서 Build output directory=`public`, Production branch 후보=`main` 검증
2. smoke/E2E/accessibility/security header 확인
3. Supabase migration은 호환성 확장만 먼저 배포
4. 정적 프런트 배포
5. 역할별 API와 관리자 기능 재확인
6. 지표/오류/Storage 증가량 관찰
7. 장애 시 정적 파일 rollback, DB는 destructive down 대신 준비된 forward-fix 실행

### 문서화

- 실제 디렉터리/entry point, 환경별 config, 관리자 onboarding/offboarding
- 개인정보 retention/runbook, 신청 재개/중단 runbook
- migration 생성/검증/적용 규칙, incident response와 credential rotation

## 8. Phase별 중단 조건

- 운영 metadata가 baseline과 다르면 migration을 적용하지 않는다.
- 관리자/후기 기능 contract test가 없으면 grant를 축소하지 않는다.
- 기존 Storage 유형 분포가 확인되지 않으면 MIME allowlist를 production에 강제하지 않는다.
- retention 기준과 backup/hold 절차가 확정되지 않으면 자동 삭제를 확대하지 않는다.
- 개인정보 노출 및 public INSERT 문제가 해결되지 않으면 신청을 재개하지 않는다.

## 9. 이번 분석 단계의 결과

초기 감사 이후 page entry를 분류하고 review inline bootstrap을 page 파일로 이동했다. repository 구조화 마무리 단계에서는 정적 배포 파일을 `public/`로 분리하고 `supabase/.temp`의 Git 추적을 해제했다. business logic, 기존 SQL, DB 데이터/정책, Cloudflare 원격 설정, Git 이력은 변경하지 않았으며 commit/push도 수행하지 않는다.

## 10. Phase 1-1 인계 상태와 다음 범위

- 완료(로컬): 운영 catalog/ACL/cron metadata 재조사, 새 forward SQL, 공개 최소 participant RPC, 후기·신청 호환 수정, 적용/containment 절차, 역할별 합성 데이터 테스트.
- 운영 DB 반영(2026-12-01): 사용자 최종 승인 후 검증된 migration 한 파일을 COMMIT하고 postflight·Advisor ERROR 0을 확인했다. 기존 migration 일괄 실행/history repair는 하지 않았다. 실제 프런트 배포·검증 상태는 최신 Phase 보고서를 따른다.
- Phase 1-2: 후기 참가자 본인 확인·초대 토큰 수명/재발급 정책 결정, 서버 제출 검증(행사/작성자/선택 일치·중복·자기 선택·동의), rate limit, 검증된 서버 snapshot 생성, 공개 review table INSERT 철회와 프런트 gateway 전환.
- 후속 보안 gate: 신청 payload/파일 metadata 서버 검증, MIME/Storage lifecycle, 보존 정책과 관리자 UUID/MFA는 해당 후속 단계에서 별도 진행한다. 신청 중단은 계속 유지한다.
- DEV 완료: 사용자 승인 후 metadata baseline과 최종 Phase 1-1 적용, guard/postflight, 실제 Auth 로그인·JWT 갱신, 사용자 JWT PostgREST/Storage/signed URL, 실제 Chrome 관리자·후기·상호 매칭 통합 통과. 실패한 테스트 도구의 필수 select/기본 필터 처리를 수정했으며 보안 guard·운영 정책은 완화하지 않았다. 성공한 실행의 합성 DB fixture만 유지하고 테스트 계정·파일은 정리했다.
- 잔여 미검증: 운영 cron 실제 실행 결과, Cloudflare Preview/Production 배포·캐시, 운영 적용 후 advisor, 미래 번호/행사 관계 호환성. 운영 호환성은 사용자 집계 8개 카운트 0 보고를 근거로 현재 전처리 불필요로 판단한다. 운영은 별도 승인과 최신 preflight 후 적용할 수 있으며 상세 결과·명령은 Phase 보고서를 따른다.
- Production 승인 후 사전 점검(2026-12-01 KST): 대상/DEV SQL 원문 동일성·public 설정·운영 preflight·GitHub push dry-run 확인 완료. 사용자가 필수로 지정한 운영 백업·복구 가능 여부가 아직 확인되지 않아 운영 DB 적용/commit/push/신규 Cloudflare 배포는 시작하지 않았다. 최신 gate와 적용 전 Advisor 결과는 Phase 보고서에 기록했다.
- 수동 백업 준비: 사용자 확인으로 Production Free/자동 백업 없음. 공식 체크섬을 검증한 Windows native PostgreSQL 17.12 client를 ignored cache에 준비하고 버전/옵션 실행만 확인했다. repo 밖의 비공개 백업 경로·전체 DB/Auth/role/config 범위·Storage 원본 제외·무결성 검사와 보호된 복구 검증 절차를 기존 Phase 보고서에 정리했다. 실제 export는 별도 경로/범위 승인 전 금지이며 백업 생성·복구 검증 전에는 운영 migration을 진행하지 않는다.
- 승인된 수동 백업 완료(2026-12-01 KST): 사용자 지정 외부 경로에 DB/Auth custom archive와 role/config·검증 자료 총 11개를 저장했다. native 명령 7개 종료 코드 0, 목록/전체 읽기·hash 재검증·예상 DATA 항목 누락 0건, 사용자+SYSTEM ACL을 모든 파일에서 확인했다. 저장 암호화는 미검증이며 실제 복구는 하지 않았다. 보존 재검토 기한은 2026-12-08 01:25:53 KST(기존 삭제 의무 우선), 자동 파기는 없다. 사용자의 최신 범위에 따라 운영 migration/restore/commit/push/Cloudflare 변경은 하지 않고 백업 결과 검토를 기다린다.

## 11. 운영 반영 재개 결과(2026-12-01)

백업 한계와 이후 변경 가능성에 대한 사용자 최종 승인 후 Phase 1-1 단일 SQL을 COMMIT했다. native preflight/migration/postflight 종료0, Advisor ERROR0/WARN4다. 이어 release commit 7870ef4의 Cloudflare Pages 성공과 네 화면·신청 닫힘·신규 RPC·정적 파일/내부 자료 검증을 완료했다. 실제 관리자 계정 로그인/읽기·사용자 기존 탭은 미검증이다. 기존16개 SQL·history·DEV baseline을 운영에 실행하지 않았다. 상세 결과는 [Phase 보고서](PHASE1_1_ACCESS_PRIVACY.md)를 따른다. 야간 분석의 일반 버그·정책·리팩토링을 구현하지 않았으며 Phase 1-2는 사용자 결정과 별도 승인 후 진행한다.
