# Phase 1-1. 데이터베이스 접근 권한 및 개인정보 보호 개선

## 1. 결과와 현재 운영 상태

2026-11-30, 기준 커밋 `7ddf63ae5dd515712f8a9036cbca9c0fbd860aee`에서 작업했다. 시작 시 작업 트리는 깨끗했다. 사용자가 기준 Production 배포 정상 완료를 확인한 상태다. repository의 `public/` 배포 구조, 기술 스택, HTML script 순서, CSS/디자인, Cloudflare 설정을 유지했다.

**Production DB와 검증된 Phase 1-1 프런트엔드를 운영에 반영했다.** 2026-12-01 07:33:36 KST DB COMMIT·preflight/postflight 성공 후 release commit `7870ef4`를 push했고 07:37:39 KST Cloudflare Pages 성공을 확인했다. Security Advisor는 ERROR 2→0, WARN 6→4다. 네 페이지·신청 중단·새 RPC·정적 파일 일치·내부 자료 비노출을 읽기 전용으로 확인했다. 실제 관리자 로그인/업무 데이터 읽기는 사용자 확인 필요다. 10절의 최신 Production 결과를 기준으로 하며 앞의 “미적용/미실행”은 당시 기록이다. 개인정보 조회·테스트 데이터 생성·삭제 함수 실행·실제 복구·신청 활성화는 하지 않았다.

초기 메타데이터 조사에서는 운영 `application_open` 행을 다시 읽지 않았으나 이후 승인된 운영 preflight와 백업 config guard가 **false**를 실제 검증했다. 신규 migration도 적용 시 false가 아니면 중단한다. 기존 application/Storage RESTRICTIVE 정책 4개의 이름·role·조건을 재확인했으며 변경하지 않았다.

## 2. 발견 및 의존 관계

| 발견 | 운영에서 확인한 근거 | 이번 조치 |
|---|---|---|
| 공개 참가자 실명·연락 식별자 노출 | postgres owner View에 invoker option 없음; anon/authenticated에 광범위 ACL. name/kakao_id/submission_id/nickname 포함 | 민감 View는 관리자 RLS로 제한, 공개 후기는 최소 RPC로 분리 |
| 일정 View가 원본 RLS 우회 | review_event_dates도 postgres owner, invoker option 없음 | invoker, 활성 dates SELECT를 두 웹 역할에 허용 |
| 삭제 함수 공개 실행 | SECURITY DEFINER, PUBLIC/anon/authenticated/service_role EXECUTE | invoker로 전환, owner/service_role만 유지 |
| event-trigger 함수 공개 실행 | rls_auto_enable에 PUBLIC/anon/authenticated/service_role EXECUTE | 웹/service_role 실행 철회, postgres owner/ensure_rls 보존 |
| 테이블 과도 권한 | 웹 역할에 TRUNCATE/TRIGGER/REFERENCES/MAINTAIN 등; 기존 application column UPDATE ACL도 별도로 존재 | table 및 column ACL 동시 철회 후 실제 사용 권한 재부여 |
| 신청 관리자 상태 위조 가능 | 신청 재개 시 table INSERT로 운영 상태 지정 가능 | column allowlist, 프런트의 selection/matching 값 전송 제거 |
| 향후 객체도 과도 권한을 상속 | public의 postgres/supabase_admin default ACL이 웹 역할에 넓은 권한 부여 | 이번 대상은 명시적으로 정리. 플랫폼 공통 defaults는 변경하지 않고 새 객체 리뷰 의무 기록 |
| 후기 사칭·선택 위조 | review INSERT WITH CHECK(true), 클라이언트가 작성자/선택/동의 지정 | Phase 1-2로 유지. 이번 변경으로 인증이 완성됐다고 보지 않음 |

`review-form-service.js`는 기존 View에서 참가자 목록을 읽고 이름·카카오 ID·submission ID와 선택 상대 snapshot을 브라우저에서 결합했다. `render-review-form.js`는 번호/닉네임/실명을 선택지에 표시했다. 개인정보를 없애려면 DB 권한과 이 두 파일을 함께 바꿔야 한다.

`review-admin-page.js`는 `review_submissions SELECT *`의 작성자 입력 이름/ID, 참가번호, 순위 번호로 득표·상호 선택을 계산한다. 민감 View를 호출하지 않는다. 신청 관리자는 `application_submissions SELECT *`, 운영 상태/AI 파일 UPDATE, `event_participants UPSERT`, 관리자 Storage를 사용한다. 이 경로의 필요한 SQL 권한과 기존 관리자 RLS를 보존했다. 별도 관리자 UI를 추가하지 않았다.

함수 호출 조사:

- `delete_expired_rejected_submissions()`: 브라우저 호출 없음. 운영 cron job 1은 active=true, `20 3 * * *`, username=`postgres`, command는 기존 함수 호출과 일치한다. cron timezone/최근 실행 성공/실제 삭제 결과는 미검증이다. cron 설정과 삭제 조건/본문을 바꾸지 않았다. 일반 로그인 관리자에게는 이제 실행권한이 없으며 기존 UI에는 영향이 없다.
- `is_application_admin()`: 두 관리자 로그인, application/review/admin_users/dates/participants와 Storage 정책이 의존한다. admin_users 자체 SELECT 정책도 이 함수를 사용하므로 invoker 전환은 정책 재귀를 일으킬 수 있다. OID와 definer를 유지하고 search_path·uid 존재 확인을 보강했다. 이메일 allowlist는 유지하며 UUID 전환/계정 backfill은 하지 않았다.
- `rls_auto_enable()`: `ensure_rls` event trigger가 CREATE TABLE/CREATE TABLE AS/SELECT INTO 후 호출한다. 웹 RPC가 아니다. definer/pg_catalog search_path/body/owner/trigger를 유지하고 불필요한 EXECUTE만 제거했다.

## 3. 변경 전후 권한

표의 “후”는 **아직 운영에 미적용**이다. authenticated는 일반 사용자와 관리자가 공유하는 SQL role이다. 관리자만 별도 DB role을 받는 구조가 아니며, 아래 SELECT/UPDATE/UPSERT 상한에 기존 관리자 RLS가 추가로 적용된다. PUBLIC 및 상속 권한은 effective privilege 함수로 확인한다.

| 객체 | 전: anon / authenticated | 후: anon | 후: authenticated 및 관리자 |
|---|---|---|---|
| application_submissions | anon INSERT/TRUNCATE/REFERENCES/TRIGGER/MAINTAIN; auth ALL + 별도 column UPDATE | 공개 입력 컬럼 INSERT만, false 상태 RLS로 거부 | 같은 INSERT allowlist; SELECT 및 운영 13컬럼 UPDATE는 관리자 RLS만 허용 |
| review_submissions | 양쪽 ALL | 후기 입력 24컬럼 INSERT, SELECT/UPDATE/DELETE 없음 | 같은 INSERT; SELECT는 관리자 RLS만 허용 |
| event_participants | 양쪽 ALL | 권한 없음 | SELECT/INSERT/UPDATE + 관리자 RLS. upsert 유지, DELETE 제거 |
| dates | 양쪽 ALL | SELECT + 활성 행 RLS | SELECT/INSERT/UPDATE; 일반 사용자는 활성 SELECT만, 관리자는 전체 관리. DELETE 제거 |
| admin_users | 양쪽 ALL | 권한 없음 | SELECT + 관리자 RLS만. allowlist 쓰기는 브라우저에서 불가 |
| site_settings | 양쪽 SELECT | application_open SELECT | 동일. 브라우저 변경 불가 |
| event_participant_public | 양쪽 ALL, owner 권한으로 RLS 우회 | 권한 없음 | SELECT + invoker 원본 관리자 RLS. 일반 인증 사용자는 0행 |
| review_event_dates | 양쪽 ALL, owner 권한으로 RLS 우회 | SELECT + invoker | SELECT + invoker; 활성 행 조회 유지 |
| get_review_participants(uuid) | 없음 | 명시적 EXECUTE | 명시적 EXECUTE; 같은 최소 공개 정보 |
| cleanup 함수 | PUBLIC/anon/auth/service_role EXECUTE, definer | 불가 | 일반/로그인 관리자 불가. postgres owner 및 service_role만 invoker 실행 |
| admin 판별 함수 | auth/service_role EXECUTE, definer | 불가 | boolean RPC 유지; 활성 allowlist+uid 확인 |
| RLS event 함수 | PUBLIC/anon/auth/service_role EXECUTE | 불가 | 웹/service_role 불가. owner/event trigger 유지 |

웹 역할의 DELETE/TRUNCATE/TRIGGER/REFERENCES/MAINTAIN은 위 대상 전체에서 제거한다. column ACL도 초기화하므로 기존 column grant가 table REVOKE를 우회하지 않는다. service_role의 기존 table 권한은 바꾸지 않는다. 함수 실행권한 축소가 service_role 삭제를 자동 실행하지는 않는다.

신청 INSERT allowlist에는 기존 공개 입력과 employment_files/profile_photos가 남는다. 운영 상태와 id/created_at/AI 사진은 제외한다. **payload와 파일 metadata 자체의 신뢰성 검증은 미완성**이므로 신청을 재개하지 않는다. payload에 상태 문자열을 넣어도 운영 상태 컬럼이 되지 않는다. 이 중복 JSONB를 관리자 권한의 근거로 사용하면 안 된다.

## 4. View 및 공개 RPC 계약

`event_participant_public`의 기존 컬럼을 삭제하지 않고 invoker로 전환했다. 기존 민감 컬럼은 관리자만 접근한다. anon grant는 철회하고 일반 authenticated는 원본 RLS 때문에 조회 행이 없다. 원본 application/participant RLS를 공개용으로 완화하지 않는다.

새 `get_review_participants(p_date_id uuid)`는 해당 날짜가 active이고 신청 상태가 selected이며 신청자/참가자의 date_id가 일치하는 행에서 다음만 반환한다. 최종 검증에서 참가번호는 `남자 N번`/`여자 N번`(N=1~999)의 전체 일치만 공개하도록 보강했다. 임의 이름/연락처/ID나 추가 문구가 있는 번호는 제외하며 원본 데이터를 수정하지 않는다. 실제 운영 번호 형식은 개인정보 미조회 원칙 때문에 확인하지 않았다. 다른 형식을 사용 중이면 후기 선택지에서 제외되므로 적용 전 호환성 확인이 필요하다.

```text
id uuid                   -- 기존 후기 participant FK 연결용
participant_number text   -- 화면에서 선택하는 행사 번호
gender text               -- 상대 성별 필터용, 알려진 enum 문자열만 반환
```

date_id는 입력 인자로 충분하므로 결과에서 제외했다. submission_id, 이름, 카카오 ID, 닉네임, 출석·운영 상태는 반환하지 않는다. null/존재하지 않는/비활성 날짜는 빈 배열이다. 다른 활성 날짜는 공개 조회할 수 있다. **이 RPC는 참가자 인증 수단이 아니다.** UUID도 연락처는 아니지만 연결 식별자이므로 Phase 1-2에서 인증 후 조회 구조를 재검토한다.

invoker만 사용하면 원본 RLS가 공개 참가자 목록까지 차단한다. 원본 개인정보 테이블 RLS를 완화하는 대신 정적·최소 SELECT projection에 한해 SECURITY DEFINER를 유지했다. owner 권한은 강하므로 고정 pg_catalog search_path, 완전 수식된 객체, 동적 SQL 없음, active/date/selected 조건, 고정 반환 필드와 명시적 ACL로 범위를 제한한다. 의도된 공개 함수이므로 내부 uid 검사를 넣지 않았으며, 공개 데이터 외 정보가 추가되면 별도 보안 검토가 필요하다.

신규 후기에는 본인이 입력한 이름·초대 카카오 ID와 참가자/선택 FK·번호만 저장한다. 타인 이름·닉네임·카카오 ID 및 reviewer_submission_id snapshot은 생성하지 않는다. 해당 기존 컬럼/기존 값은 보존한다. 공개 INSERT에서 이 snapshot 컬럼의 직접 지정도 거부한다. 현재 관리자 번호 기반 득표/상호 매칭은 유지되지만, 신규 snapshot을 별도로 소비하는 미확인 외부 시스템은 배포 전 확인이 필요하다.

1:1 신청은 matching_status를 브라우저가 쓰지 않고 기존 NULL default를 따른다. 현재 관리자 normalize 함수가 NULL을 unmatched로 표시하므로 화면 의미는 유지된다. DB에서 NULL과 문자열 unmatched를 구분하는 외부 소비자는 미검증이다.

## 5. 파일 목록

- `public/src/js/services/application-form-service.js`: 공개 입력에서 selection/matching 상태 제거.
- `public/src/js/services/review-form-service.js`: 최소 RPC 전환, private enrichment와 payload console 기록 제거.
- `public/src/js/ui/render-review-form.js`: 참가번호만 선택지에 표시.
- `public/index.html`, `public/review.html`: 변경된 세 JS에 `?v=phase1-1-final`을 붙여 기존 script 캐시 재사용을 줄임. 순서·UI 변경 없음.
- `supabase/migrations/20261130115736_phase1_1_access_privacy.sql`: 새 forward migration.
- `supabase/verification/phase1-1-metadata.sql`: 적용 전후 catalog/ACL/effective privilege 비교.
- `supabase/verification/phase1-1-preflight.sql`, `phase1-1-postflight.sql`: read-only transaction에서 기존 migration의 guard/권한 검증과 metadata 출력을 실행하는 사전/사후 확인 파일. 본문 개인정보를 조회하지 않고 공개 설정 flag와 cron 설정만 추가 확인한다.
- `supabase/verification/phase1-1-compatibility-counts.sql`: 별도 승인 후 실행할 참가번호/행사 연결 집계 SELECT. 이번에는 실행하지 않았고 preflight/postflight에 포함하지 않는다.
- `supabase/recovery/phase1-1-containment.sql`: 민감 경로 제한을 유지하는 비상 차단.
- `supabase/tests/phase1-1-baseline.sql`, `phase1-1-fixtures.sql`, `phase1-1-contract.sql`: 운영 metadata 기반 최소 재현, 합성 fixture, 역할 contract.
- `supabase/tests/phase1-1-services.test.cjs`, `phase1-1-browser-smoke.cjs`: 외부 서비스 없이 service 및 브라우저 검증.
- `supabase/tests/phase1-1-postgrest-test.py`: loopback 실제 PostgREST HTTP, guard 훼손, cache reload, 구·신 DB API 계약 검증. Auth/Storage는 SQL stub이며 실제 Supabase 전체 스택 테스트가 아님.
- `docs/DATABASE_DESIGN.md`, `SECURITY_AUDIT.md`, `REFACTORING_PLAN.md`, `SYSTEM_ARCHITECTURE.md`, 본 문서, `supabase/README.md`: 현재 운영과 적용 예정 상태, 절차·한계 갱신.

## 6. Drift 및 적용 순서

운영 PostgreSQL은 17.6이며 migration history는 재조회에서도 빈 목록이다. 기존 로컬 SQL은 16개이고, 이번에 새 파일 1개를 추가했다. 로컬 `religion`, matching status CHECK는 운영에 없고, 운영에는 넓은 ACL/별도 column UPDATE/event trigger/authenticated permissive 정책 등 로컬 이력만으로 재현되지 않는 구성이 있다. 과거 migration에는 데이터 UPDATE/컬럼·View DROP도 있으므로 `db push`로 모두 실행하거나 history를 임의 repair하지 않는다.

아래는 **향후 별도 승인된 운영 적용 절차**이며 이번에 실행하지 않았다.

1. 운영 담당자가 현재 schema-only 정의, table/column/function ACL, policies, View options, cron owner/command, default ACL을 내부 보관한다. 개인정보 dump를 만들지 않는다. [`phase1-1-metadata.sql`](../supabase/verification/phase1-1-metadata.sql)을 읽기 전용으로 실행해 본 보고서/격리 baseline과 대조한다. 예상 외 policy/상속/함수/컬럼 변경이 있으면 적용을 중단한다. SQL 내부 guard는 전체 drift 비교의 대체물이 아니다.
2. `application_open=false`와 4개 RESTRICTIVE 정책의 **조건과 역할까지** 확인한다. 기존 보존 정책과 cron 예약을 임의 조정하지 않는다. 운영 백업/복구 가능 여부는 담당자가 확인한다.
3. 개인정보를 복사하지 않는 격리 Supabase 환경에서 실제 Auth/PostgREST/Storage API 및 advisor를 검증한다. 아래 PostgreSQL stub 테스트만으로 플랫폼 통합을 완료 처리하지 않는다.
4. Cloudflare Preview에 수정 프런트와 격리 DB를 연결해 후기/관리자 계약을 확인한다. 저장소의 운영 URL을 우연히 사용하지 않도록 Preview 연결 대상을 확인한다. Dashboard/output/redirect/header/Auth 설정은 이번 변경에 포함하지 않는다.
5. 운영 적용 승인 후 SQL과 새 프런트를 같은 배포 작업으로 준비한다. **구 프런트는 View의 민감 필드를 요구하므로 DB cutover 후 그대로 사용할 수 없다.** 잠시 후기 이용을 피하는 배포 시간과 캐시/열린 탭 새로고침 안내를 준비한다. 무중단 전환은 이번 단일 migration에서 보장하지 않는다. 홈페이지/관리자 경로와 신청 닫힘은 유지한다.
6. SQL Editor 또는 승인된 DB 연결에서 **신규 migration 한 파일만**, postgres owner로 처음부터 끝까지 실행한다. 트랜잭션/timeout/guard가 실패하면 COMMIT하지 않고 ROLLBACK한다. 과거 migration 실행·데이터 rewrite·cleanup 호출은 하지 않는다.
7. 준비한 새 정적 프런트를 `public/` 기준으로 배포하고 열린 후기 탭을 새로고침한다. RPC와 revocation은 SQL transaction 안에서 함께 확정되고 `NOTIFY pgrst`가 cache reload를 요청한다. 실제 반영 여부는 확인해야 한다.
8. metadata diff로 표의 권한·PUBLIC 상속·column grant와 정책 보존을 확인한다. 운영 개인정보를 반환하는 쿼리와 삭제 함수 호출을 검증으로 사용하지 않는다. 실제 역할별 기능은 격리 환경에서 검증하고 운영에선 승인된 테스트 절차만 사용한다.
9. 운영 적용 후 security advisor와 정상 홈페이지/로그인/후기 페이지/신청 닫힘 상태를 확인한다. 두 View의 [definer 경고](https://supabase.com/docs/guides/database/database-linter?lint=0010_security_definer_view)는 해소 기대 대상이다. 공개 projection RPC 및 관리자 판별의 [익명](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable)/[인증 사용자 definer 경고](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable)는 의도된 예외를 검토한다. leaked password protection 경고는 별도 미조치다.

## 7. 문제 발생 시 복구

- COMMIT 전 실패: 전체 ROLLBACK. SQL은 기존 행을 바꾸지 않으므로 별도 데이터 복구를 실행하지 않는다. lock timeout은 원인 확인 후 다시 검토한다.
- COMMIT 후 프런트/RPC 호환 오류: 새로운 안전 계약을 지원하는 검증된 프런트로 redeploy하거나 같은 계약 안에서 forward-fix한다. `7ddf63a`의 구 후기 service를 그대로 rollback하면 권한 거부가 발생한다. 개인정보 노출을 되살리는 View option/GRANT 복원은 하지 않는다.
- 새 공개 RPC에서 예상 외 노출이 발견되면 [`phase1-1-containment.sql`](../supabase/recovery/phase1-1-containment.sql)을 별도 승인 후 적용한다. 공개 participant RPC만 차단하며 홈페이지, 관리자 원본 조회, 신청 중단, 기존 데이터/Storage/cron은 유지한다. 후기 참가자 선택은 복구 전까지 사용할 수 없다.
- 관리자 permission 오류: 원격 metadata와 실패 operation만 확인한다. 기존 관리자 RLS 및 USING/WITH CHECK를 보존한 상태에서 누락된 **특정 operation/column만** forward migration으로 추가한다. ALL/DELETE/TRUNCATE나 일반 사용자 RLS 완화로 복구하지 않는다.
- containment 이후: 격리 검증된 projection 함수·필요한 EXECUTE만 복원한다. 본 migration 재적용도 격리 환경에서 검증했지만, 운영에서 발생한 drift를 다시 비교한 뒤 승인된 forward-fix로 기록한다. 위험한 구 ACL을 자동 복원하는 down SQL은 제공하지 않는다.
- 권한 변경 자체로 데이터가 사라질 수는 없다. 별도 운영 주체/cron의 실제 변경이 의심되면 원인을 조사하고 기존 backup 절차를 사용한다. cleanup/과거 SQL을 데이터 복구용으로 실행하지 않는다.

## 8. 테스트 결과

| 검증 | 결과와 한계 |
|---|---|
| 원격 조사 | catalog/정책/ACL/함수/View/cron/migration history/security advisor 읽기 전용 완료. 실제 행·사진·파일·payload·로그는 미조회 |
| PostgreSQL 17.7 격리 실행 | 운영 catalog로 6개 public 테이블/두 View/함수/정책/column ACL/event trigger/broad defaults를 재현. Auth/Storage/cron은 최소 stub, 모든 fixture는 합성 |
| SQL 역할 contract | anon/일반 authenticated/활성 admin 허용·거부 통과. 민감 View·base 개인정보 차단, cleanup deny, public 최소 필드/비활성 날짜 차단, 관리자 read/update/upsert, 후기 INSERT, 신청·Storage false 차단 통과 |
| SQL 입력 권한 | 격리 transaction에서만 true를 잠시 모의하여 정상 입력 허용 및 payment/selection/matching/admin_note 직접 지정 거부 확인. admin default 확인 |
| 기존 데이터/RLS | migration 전후 합성 6개 테이블+Storage 전체 JSON snapshot 동일. dates 공개 SELECT 역할 확장 외 private/Storage 정책 동일. 기존 후기 snapshot 유지 |
| 내부 경로 | local synthetic cleanup은 service_role에서 동작하고 일반/로그인 관리자는 거부됨. event trigger가 새 합성 public table의 RLS를 활성화함. 실제 cron scheduling/service job 실행은 아님 |
| 복구/반복 적용 | containment SQL, migration 재적용, 전체 contract 재검증 통과. SQL contract는 ROLLBACK 후 fixture snapshot 복원 확인 |
| JavaScript | Node built-in test 7개 통과: RPC 응답 privacy projection, 후기 FK/입력 mapping, 오류 전파, payload 미로그, 신청 닫힘/실패 시 차단, 관리자 컬럼 미전송 |
| 브라우저 | 기존 설치 Playwright/Chrome + mock SDK, 외부 요청 전부 차단. 4개 진입점 × 360/420/768/1440px 가로 overflow 없음, 로컬 자산 35개 200, runtime pageerror 없음. 직접 신청 hash 닫힘/비활성 링크/번호 전용 후기 선택/로그인 키보드/모의 관리자 로그인·로그아웃 통과 |
| 기본 검사 | git diff --check, git status, 변경 참조 경로 및 문서 링크/code fence 검사 완료 |

위 표는 최초 격리 검증 기록이다. 후속 최종 검증에서는 JS 8개와 실제 standalone PostgREST RPC/column grants/schema cache까지 확인했다. 상세 구분은 아래 최종 검증 절을 기준으로 한다.

**계속 미검증:** 운영 적용 후 역할·advisor 결과, 실제 Supabase Auth 이메일 로그인·session/JWT 갱신, Supabase 호스팅 PostgREST 버전과 gateway 설정의 일치, Storage HTTP upload/signed URL와 기존 파일 접근, 최근 cron 성공 및 보존 lifecycle, Cloudflare Preview/Production 배포, 실제 운영 번호 형식·행사 관계. 실제 운영 데이터 보존 상태는 행을 읽지 않았으므로 확인하지 않았다. 로컬 migration에 기존 데이터 DML이 없고 합성 데이터 보존 테스트가 통과한 근거만 제공한다. 전체 접근성/screen reader 감사는 수행하지 않았다.

재현 명령(새 로컬 PostgreSQL 17 cluster, postgres superuser, 반드시 loopback disposable DB):

```powershell
createdb -h 127.0.0.1 -p 55431 -U postgres cheongchun_phase11_test
psql -X -h 127.0.0.1 -p 55431 -U postgres -d cheongchun_phase11_test -v ON_ERROR_STOP=1 -f supabase/tests/phase1-1-baseline.sql
psql -X -h 127.0.0.1 -p 55431 -U postgres -d cheongchun_phase11_test -v ON_ERROR_STOP=1 -f supabase/tests/phase1-1-fixtures.sql
psql -X -h 127.0.0.1 -p 55431 -U postgres -d cheongchun_phase11_test -v ON_ERROR_STOP=1 -f supabase/migrations/20261130115736_phase1_1_access_privacy.sql
psql -X -h 127.0.0.1 -p 55431 -U postgres -d cheongchun_phase11_test -v ON_ERROR_STOP=1 -f supabase/tests/phase1-1-contract.sql
node --test supabase/tests/phase1-1-services.test.cjs
# Browser smoke uses an existing local playwright-core and Chrome installation.
# Set PLAYWRIGHT_CORE_PATH/BROWSER_EXECUTABLE to their local paths if needed.
node supabase/tests/phase1-1-browser-smoke.cjs
```

테스트 baseline은 운영 전체 schema dump가 아니라 이번 계약을 재현하는 최소 fixture다. 실제 Storage 서비스/pg_cron scheduler/Auth 서버는 포함하지 않는다. 새 runtime/library를 애플리케이션에 추가하지 않았다. 검증용 PostgreSQL/CLI는 ignored `.cache/`에 임시로 사용했다.

## 9. Phase 1-2 및 후속 범위

1. 참가자 본인 인증(행사별 토큰의 발급·만료·재발급·유출 대응 정책)을 결정한다. 공개 번호/UUID/이름을 인증 비밀로 쓰지 않는다.
2. 서버 제출 경로에서 작성자·활성 행사·선택 상대·동일 행사·중복/자기 선택·필수 동의를 검증한다. 요청량 제한과 중복 제출 정책을 정한다.
3. 검증된 서버가 연락처/snapshot을 생성하고 공개 review table INSERT를 철회한다. 과거 후기/매칭 결과를 rewrite하지 않고 호환성을 검증한다.
4. 공개 participant projection을 인증 후 조회로 줄일지 결정한다. 이번 공개 RPC만으로 후기 위조가 막힌다고 판단하지 않는다.

신청 서버 allowlist/파일 metadata 검증, Storage MIME·lifecycle, 행사 후 보존 정책, 관리자 UUID/MFA와 조직 계정 권한 점검은 해당 후속 보안 단계다. 이번에 임의 진행하지 않았으며 신청 재개 조건도 충족하지 않았다.

## 10. 운영 적용 전 최종 통합 검증

### 추가 발견과 수정

- 기존 guard는 RESTRICTIVE 이름/개수만 확인했다. 이름이 같아도 조건=true, 잘못된 role, 관리자 WITH CHECK 완화, 추가 permissive 정책을 놓칠 수 있었다. 6개 테이블과 storage.objects의 **20개 전체 정책 manifest**를 명령/역할/permissive/USING/WITH CHECK까지 비교하도록 바꿨다. deparse 공백만 무시하고 예기치 않은 추가 정책도 중단한다. active dates SELECT role은 알려진 적용 전/후 두 상태만 허용한다.
- storage.objects RLS 활성, private table owner, 실행자 postgres, 웹 role의 SUPERUSER/BYPASSRLS/상속 금지, 함수 owner/overload와 ensure_rls, View 정의/owner, service_role DELETE/BYPASSRLS, 기존 cron 1개의 정확한 schedule/command/role을 확인한다. 설정이 false인지 확인하면서 FOR SHARE로 잠가 적용 transaction 도중 동시 재개를 막는다. 실제 동시 경쟁 상황 테스트는 수행하지 않았다.
- postflight는 8개 객체 모든 컬럼의 SELECT/INSERT/UPDATE와 table 상한, 불필요한 권한, 함수 PUBLIC 및 effective EXECUTE, invoker/definer/search_path/반환 필드를 확인한다. column GRANT나 PUBLIC EXECUTE가 다시 섞이면 COMMIT하지 않는다.
- 공개 RPC가 참가자와 신청자의 행사 일치 여부를 확인하지 않았고, 참가번호가 text여서 이름/전화/ID가 들어갈 수 있었다. date_id 일치와 번호 형식 제한을 추가했다. 다른 형식·null 행사·다른 행사 관계는 공개 목록에서 제외한다. 선택지와 기존 번호 기반 매칭을 유지하며 본인 인증은 추가하지 않았다.
- 변경 JS에 query version을 붙였다. 실제 CDN 캐시/브라우저 열린 탭을 강제로 갱신하는 기능은 아니며 아래 배포 절차가 필요하다.

### 운영 읽기 전용 재확인

기존 metadata SQL의 네 SELECT와 보강 catalog 조회를 사용했다. 6개 public table의 **110개 컬럼**이 합성 baseline과 이름/타입/nullability/default 기준으로 일치했다. 운영은 과거 DROP으로 ordinal gap이 있고 fixture는 연속 ordinal이라는 차이가 있으나 모든 호출은 컬럼 이름을 사용한다. storage.objects는 운영 15컬럼, RLS=true, owner=supabase_storage_admin이며 테스트의 3컬럼 stub과 같다고 보지 않는다.

관리자 SELECT/UPDATE(USING과 WITH CHECK)/participants ALL 정책과 역할, 두 View의 invoker 미설정, 함수 postgres owner/기존 공개 EXECUTE, `ensure_rls`, postgres cron 1개(`20 3 * * *`, active, 기존 command), 빈 migration history를 재확인했다. 기존 핵심 정책은 baseline과 일치했다. 운영 `application_open` 값과 실제 행·사진·파일은 읽지 않았다. 운영은 여전히 미적용이다.

4개 차단 정책의 정확한 의미는 다음과 같으며 모두 RESTRICTIVE INSERT다. 함수·테이블은 public schema 객체다.

```sql
-- application_submissions / anon, authenticated 각각 한 정책
COALESCE((SELECT site_settings.enabled FROM site_settings
          WHERE site_settings.key = 'application_open'::text), false)
-- storage.objects / anon
((bucket_id <> 'application-files'::text) OR
 COALESCE((SELECT site_settings.enabled FROM site_settings
           WHERE site_settings.key = 'application_open'::text), false))
-- storage.objects / authenticated
((bucket_id <> 'application-files'::text) OR
 (SELECT is_application_admin() AS is_application_admin) OR
 COALESCE((SELECT site_settings.enabled FROM site_settings
           WHERE site_settings.key = 'application_open'::text), false))
```

### 이번에 실제 실행한 검증과 한계

| 범위 | 결과 |
|---|---|
| 최종 PostgreSQL 17.7 SQL | 전체 역할 contract, free-text 번호/다른 행사/null 행사 차단, 일반 인증 후기 INSERT, 비활성 관리자/uid 없는 관리자 거부, 기존 합성 데이터 snapshot 보존 통과 |
| Guard 훼손 15건 | false 설정 위반, restrictive 조건/role, Storage RLS off, 관리자 WITH CHECK, 추가 SELECT, 웹 BYPASSRLS/상속, 함수 owner/overload, cron/View 변경, 숨은 column SELECT, 관리자 column INSERT, PUBLIC EXECUTE 주입 모두 실패·rollback 확인 |
| 실제 PostgREST 16.6 HTTP | anon/regular/admin 역할별 401/403 또는 RLS 0행, admin 판별/신청 조회·상태 PATCH/일정 PATCH/참가자 UPSERT, 익명·일반 후기 INSERT, 공개 RPC 필드/비활성·없는·null 행사, 관리자 컬럼 INSERT 거부 통과 |
| 실제 cache reload | 서버를 구 synthetic DB 상태에서 시작. 새 RPC는 먼저 404/PGRST202, migration NOTIFY/COMMIT 뒤 재시작 없이 200/빈 배열로 전환됨 |
| Storage RLS 부분 검증 | SQL 및 PostgREST의 **stub storage.objects 행 INSERT/SELECT**로 일반 사용자 거부·관리자 허용 확인. 실제 파일 업로드/다운로드/signed URL 검증은 아님 |
| Auth 부분 검증 | 임시 로컬 서명키로 생성한 테스트 JWT를 실제 PostgREST가 검증하고 role 전환함. auth.uid/email은 SQL stub. GoTrue 로그인·사용자 생성·refresh는 실행하지 않음 |
| JS/매칭 | Node 8개 통과. private snapshot이 있는 구 synthetic 후기와 없는 신 후기의 득표·상호 선택 결과가 동일함. 기존 1·2순위 계산을 유지하며 3순위 규칙을 바꾸지 않음 |
| 브라우저 | 네 진입점×네 viewport, 로컬 35개 자산 200, mock SDK 화면/키보드/신청 닫힘/로그인·로그아웃 재검증 통과. 실제 Auth 로그인 UI 통합은 아님 |
| 복구 | containment 적용 후 anon/auth RPC execute=false, 최종 migration 재적용과 전체 SQL contract 통과. 기존 합성 데이터 snapshot 일치 |

Docker/Podman 실행 파일과 Docker daemon pipe가 없고 기존 Supabase development branch도 빈 목록이다. 설치/시스템 구성을 변경하거나 운영 데이터를 복사하지 않았다. 따라서 **Supabase 로컬 전체 스택 또는 실제 격리 Supabase Auth/Storage 통합 검증은 구성하지 못했다.** standalone PostgREST 16.6+PostgreSQL 17.7은 부분 통합 테스트다. 운영의 PostgreSQL은 17.6이고 hosted PostgREST 버전은 미검증이다. 이 차이를 전체 Supabase 통과로 보고하지 않는다. 공식 요구사항: [Supabase local development](https://supabase.com/docs/guides/local-development). 실제 NOTIFY 동작 기준: [PostgREST schema cache](https://docs.postgrest.org/en/stable/references/schema_cache.html).

재현할 때 HTTP test는 별도 새 baseline/fixtures에서 시작해야 한다. 기존 재현 명령 중 migration을 실행하기 **전**에 다음을 실행하면 test가 migration을 적용한다. 이 테스트는 loopback/고정 disposable DB만 사용하고 합성 데이터를 실제 변경하므로 SQL snapshot contract와 별도 fresh fixture로 실행한다.

```powershell
$env:PHASE11_PSQL = (Get-Command psql).Source
$env:PHASE11_POSTGREST = (Get-Command postgrest).Source
python supabase/tests/phase1-1-postgrest-test.py
```

### 배포 호환성 및 최종 판단

| 조합 | 후기 경로 | 근거 |
|---|---|---|
| 구 프런트 + 구 DB | 기존 동작/기존 노출 유지 | synthetic HTTP의 legacy View 요청 200 |
| 신 프런트 + 구 DB | 목록/제출 실패 | 새 RPC 없음: 실제 HTTP 404/PGRST202; service가 오류를 전파하므로 후기 INSERT 진행 안 함 |
| 구 프런트 + 신 DB | 목록/제출 실패 | legacy anon View 401, 구 코드의 private snapshot INSERT 컬럼도 권한 없음 |
| 신 프런트 + 신 DB | 로컬 SQL/HTTP/JS 계약 통과 | 실제 Supabase Auth/Storage, 실제 운영 형식/관계·외부 소비자 호환성은 미검증 |

**최종 판단: 즉시 운영 적용은 보류한다.** pending SQL의 로컬·부분 통합 검증은 완료했지만 실제 격리 Supabase의 관리자 로그인·토큰 갱신·Storage 파일 접근/업로드·signed URL, Preview 연결, 실제 번호 형식/행사 연결 호환성 확인이 남아 있다. 데이터 조회 제한 때문에 실제 번호/관계가 새 공개 필터를 통과하는지는 판정하지 않았다. 이 제한을 해결하려고 운영 행을 조회/수정하거나 DB 보안을 완화하지 않았다. 운영자에게 확인된 비개인 형식 명세나 별도 승인된 개인정보 비노출 검증 근거가 필요하다. 후기 인증은 Phase 1-2로 남는다.

### 사용자용 정확한 적용 명령과 순서(미실행)

다음은 위 미검증 gate 해소와 **별도 운영 적용 승인 후** 실행할 절차다. 지금 실행하라는 승인이 아니다. PostgreSQL `psql`이 설치된 작업 환경에서 저장소 루트를 작업 디렉터리로 사용한다. 비밀번호는 `-W` prompt로만 입력한다. 직접 연결 host가 IPv6 환경에서 연결되지 않으면 Dashboard Connect의 session pooler host/port/username을 사용하되 DB role이 postgres인지 확인한다. secret을 파일·명령 인자·Git에 저장하지 않는다.

1. 격리 Supabase에서 남은 Auth/Storage와 Preview 검증을 끝낸다. 검토된 신규 정적 배포 산출물을 미리 준비한다. 운영 적용 중 다른 담당자가 정책/설정을 변경하지 않도록 작업 시간을 잡는다. 후기 신규 작성·열린 탭 사용을 잠시 중단하도록 운영자가 안내한다.
2. 아래 명령으로 catalog만 읽고 내부 `.cache`에 보관한다. report의 전 상태/guard manifest와 대조하며 차이가 있으면 중단한다. false 값은 migration 자체가 검증하며 현재 작업에서 운영 행을 따로 읽지 않았다.

```powershell
New-Item -ItemType Directory -Force .cache | Out-Null
psql -X -W -h db.zvyjsibehrbpcmeztkln.supabase.co -p 5432 -U postgres -d "dbname=postgres sslmode=require" -v ON_ERROR_STOP=1 -f supabase/verification/phase1-1-preflight.sql -o .cache/phase1-1-production-before.txt
```

3. 대상 프로젝트/role/백업 가용성·동일 frontend 산출물·후기 중단 시간을 확인한 뒤 **이 미적용 파일 하나만** 실행한다. 과거 migration, baseline/fixtures, 테스트 스크립트, `supabase db push`는 운영에 실행하지 않는다. `ON_ERROR_STOP` 및 연결 종료 시 실패 transaction은 rollback된다.

```powershell
psql -X -W -h db.zvyjsibehrbpcmeztkln.supabase.co -p 5432 -U postgres -d "dbname=postgres sslmode=require" -v ON_ERROR_STOP=1 -f supabase/migrations/20261130115736_phase1_1_access_privacy.sql
```

4. 성공한 경우 기존 승인된 Cloudflare Pages 배포 경로로 신규 `public/` 산출물을 배포한다. repository 연동 배포라면 별도 승인된 commit/push/release 절차를 사용한다. 이 작업에서는 수행하지 않았다. output=`public`, branch=`main`과 원격 설정은 변경하지 않는다. Cloudflare 설정/배포 권한과 기존 배포 방식은 이번에 검증하지 못했으므로 새로운 CLI 배포 명령을 임의로 추가하지 않는다.
5. 새 HTML이 `?v=phase1-1-final` 3개 script URL을 가리키는지 배포 응답에서 확인한다. 오래된 HTML은 버전 URL을 알 수 없으므로 HTML을 새로 받아야 한다. 열린 후기 탭을 닫고 새로 열거나 강력 새로고침한다. 자동 갱신·완전한 캐시 무효화를 보장하지 않는다. 오래된 HTML이 계속 제공되면 후기 중단을 유지하고 기존 승인된 배포/캐시 조치로 해결한다. 구 파일로 rollback하면서 민감 View grant를 되살리지 않는다. 이미 클라이언트가 받은 과거 개인정보를 DB 권한 변경으로 회수할 수는 없다.
6. 아래 읽기 전용 metadata 비교로 View options/RLS/컬럼 권한/PUBLIC와 상속/cron 보존을 확인하고 security advisor를 확인한다. 실제 개인정보 SELECT나 cleanup 실행을 smoke test로 사용하지 않는다. 홈페이지/신청 닫힘과 로그인 진입 화면만 비개인 상태로 확인한다. 실제 데이터가 나오는 관리자 화면·새 운영 후기/업로드를 테스트용으로 사용하지 않는다.

```powershell
psql -X -W -h db.zvyjsibehrbpcmeztkln.supabase.co -p 5432 -U postgres -d "dbname=postgres sslmode=require" -v ON_ERROR_STOP=1 -f supabase/verification/phase1-1-postflight.sql -o .cache/phase1-1-production-after.txt
```

7. 권한 오류는 후기 중단을 유지하고 해당 column/operation만 확인해 격리 환경에서 forward-fix한다. 새 공개 RPC에 노출 문제가 있으면 별도 승인 후 아래 containment를 실행한다. 기존 RLS/비공개 제한은 유지하며 후기 선택은 복구 전까지 사용할 수 없다. 이후 수정본 SQL/정적 파일을 함께 재검증한다.

```powershell
psql -X -W -h db.zvyjsibehrbpcmeztkln.supabase.co -p 5432 -U postgres -d "dbname=postgres sslmode=require" -v ON_ERROR_STOP=1 -f supabase/recovery/phase1-1-containment.sql
```

동일 pending migration 파일을 보강했으며 운영 적용된 과거 SQL은 수정하지 않았다. 이번 추가 검증에서는 별도 보고서를 생성하지 않았고 Git commit/push·원격 DB 변경·Cloudflare 변경·운영 개인정보 조회를 하지 않았다.

### 최종 배포 준비 확정 및 잔여 항목

이번 요청에서는 이미 통과한 PostgreSQL/PostgREST/JS/브라우저 테스트를 재실행하지 않았다. Docker/Podman 실행 파일, Docker daemon pipe와 알려진 설치 경로가 없고 Supabase CLI도 PATH에 없었다. `wsl --status`는 `Wsl/E_ACCESSDENIED`로 실패했다. 컨테이너 실행 전제가 없어 `supabase start`를 반복 실행하거나 Docker/WSL 설치·시스템 권한 변경을 시도하지 않았다. Windows의 Docker 없는 native stack도 지원 대상이 아니므로 실제 Auth/Storage 통합은 **실행하지 못했다**. 근거: [Supabase 로컬 개발 요구사항](https://supabase.com/docs/guides/local-development). CLI만 추가한다고 Docker 부재가 해결되지는 않는다.

대안은 Docker를 사용할 수 있는 별도 개발 PC 또는 별도 승인된 격리 Supabase 테스트 프로젝트다. 운영 프로젝트를 테스트용으로 사용하지 않는다. 로컬 대안을 사용할 때도 repository root에서 과거 migration을 자동 실행하지 않도록 **빈 별도 작업 폴더**에서 시작한다. 운영 데이터를 복사하지 않고 public schema-only 정의와 합성 사용자/파일만 사용해야 하며 기존 `phase1-1-baseline.sql`의 Auth/Storage stub을 실제 Supabase 시스템 schema 위에 실행하지 않는다. 기존 16개 SQL을 복사·일괄 실행하지 않는다.

실제 통합 환경이 준비되면 확인할 최소 계약은 다음과 같다. 이는 실행 완료 결과가 아니다.

1. 합성 관리자와 일반 사용자를 실제 Auth로 로그인하고, 관리자 allowlist에 해당하는 계정만 admin RPC=true인지 확인한다. 각 refresh token으로 access token을 갱신한 후에도 구분이 유지돼야 한다.
2. application_open=false를 유지한 채 관리자 신청 조회/상태 변경, 일정 및 참가자 upsert를 합성 행으로 확인한다. 일반 사용자의 운영 상태 INSERT/UPDATE와 신규 신청은 거부돼야 한다.
3. private application-files bucket에 합성 파일만 사용한다. 관리자는 업로드·조회·signed URL 생성과 URL 접근이 성공해야 한다. 일반 사용자는 direct 조회/list/upload/signed URL 발급이 실패해야 한다. signed URL을 받은 누구나 만료 전 접근할 수 있는 특성은 일반 사용자의 권한 획득과 구분한다. 사용자에게 발급된 실제 운영 signed URL/파일은 테스트에 쓰지 않는다. [Supabase private bucket·signed URL 설명](https://supabase.com/docs/guides/storage/serving/downloads#private-buckets)

#### 소스와 기존 제약으로 확인한 호환성

- 후기 폼은 `남자 3번 / 여자 5번`을 예시로 보여주지만 입력은 text이고 번호 정규식 검증은 없다. 예시만으로 실제 운영값이 신규 `남자 N번`/`여자 N번`(1~999) 형식을 따른다고 판정할 수 없다.
- `event_participants.participant_number`는 nullable text다. `(date_id, participant_number)`의 비어 있지 않은 값 unique만 있고 번호 형식 CHECK는 없다. 관리자 페이지의 participant upsert는 `date_id/submission_id/attendance_status`만 보내므로 새 참가자의 번호는 자동 부여되지 않는다. 별도 Dashboard/운영 입력 경로의 형식은 미확인이다. 번호가 비어 있는 행은 기존 후기 UI도 제외하므로 그 자체를 신규 필터 회귀로 세지 않는다.
- 관리자 normalize는 `row.date_id || payload.date_id`를 사용하고 participant upsert는 이 정규화 값을 사용한다. raw application.date_id가 NULL인데 payload에 행사 ID가 있으면 participant 생성은 가능하지만 신규 RPC의 raw date_id 일치 조건에서는 제외된다. 현재 신청 서비스는 일정 조회 결과를 raw date_id에 저장하지만 과거 행과 외부 수동 배정까지 보장하지는 못한다.
- FK는 각 행사/신청의 존재를 보장할 뿐 두 date_id의 동일성을 보장하지 않는다. 같은 신청의 서로 다른 행사 배정도 기존 unique 제약으로는 가능하다. 기존 데이터를 바꾸거나 관계 조건을 완화하지 않았다.

따라서 집계 확인 전에는 호환성을 확정하지 않는다. [`phase1-1-compatibility-counts.sql`](../supabase/verification/phase1-1-compatibility-counts.sql)은 전체 대상의 카운트 **한 행만** 반환한다. 개인별/행사별 그룹, ID·번호·이름·연락처·payload·사진·샘플은 반환하지 않는다. 이번에는 실행하지 않았으며 아래 명령도 **집계 조회에 대한 별도 승인 후에만** 실행한다. preflight/postflight는 이 쿼리를 자동 실행하지 않는다.

```powershell
psql -X -W -h db.zvyjsibehrbpcmeztkln.supabase.co -p 5432 -U postgres -d "dbname=postgres sslmode=require" -v ON_ERROR_STOP=1 -c "BEGIN READ ONLY; SET LOCAL statement_timeout = '10s';" -f supabase/verification/phase1-1-compatibility-counts.sql -c "ROLLBACK;"
```

판정은 `total_new_exclusions=0` 및 기존/신규 노출 대상 수 일치가 기본이다. 제외 건수가 있으면 배포를 멈추고 운영자가 영향과 의도된 제외 여부를 검토해야 한다. 번호 형식·NULL 행사·행사 불일치 카운트는 서로 겹치므로 합산하지 않는다. 활성 selected 대상이 0이면 신규 회귀 없음만 확인할 수 있고 미래 배정 규칙의 증거는 아니다. 향후 번호 배정 담당자도 공개 가능한 번호 형식과 행사 연결 규칙을 확인해야 한다. 쿼리 결과가 0이라고 본인 인증이 완성되는 것은 아니다.

#### 확정 산출물과 배포 경계

| 산출물 | 확정 파일 / 역할 |
|---|---|
| 최종 migration | `supabase/migrations/20261130115736_phase1_1_access_privacy.sql` — 이번 요청에서 변경하지 않음 |
| 사전 검증 | `supabase/verification/phase1-1-preflight.sql` — read-only guard/false flag/metadata, 대상 role=postgres 확인 |
| 승인 대기 집계 | `supabase/verification/phase1-1-compatibility-counts.sql` — 별도 승인 후 한 번 실행, 결과 해석 후 배포 판단 |
| 사후 검증 | `supabase/verification/phase1-1-postflight.sql` — read-only guard+column/PUBLIC 권한 검증+metadata |
| 복구 | `supabase/recovery/phase1-1-containment.sql` — 새 RPC 차단, 민감 View/삭제 함수 권한을 복원하지 않음 |

최종 migration 파일의 SHA256은 `11bf7be28f35811f0327207d60db3cd8ebb820d185df150b2c76264b84cf8716`이다. 이번 준비 작업에서 변경되지 않았음을 확인했다. 실행 전 `Get-FileHash supabase/migrations/20261130115736_phase1_1_access_privacy.sql -Algorithm SHA256`로 검토한 파일과 같은지 확인할 수 있다.

새 preflight/postflight는 기존에 통과한 migration의 guard/verify 블록에서 추출했다. preflight/postflight의 설정 확인은 read-only이므로 row lock을 잡지 않고, migration은 기존 FOR SHARE를 유지한다. 이번에는 추출 일치/참조/문서/SQL 정적 검사를 했으며 새 실행 파일을 DB에서 재실행하지 않았다. 운영 실행 시 guard 오류나 metadata drift가 있으면 중단한다. 보고서의 오래된 SQL 사본과 깨진 제목 중복은 제거하고 아래 최신 원본 한 벌만 유지한다.

| 배포 전 반드시 해소할 항목 | 배포 후에만 확인할 수 있는 항목 |
|---|---|
| 실제 격리 Auth 로그인/refresh 및 관리자·일반 권한 구분 | 운영 적용 후 metadata/권한/cron 보존과 advisor |
| 실제 격리 Storage 업로드·조회·signed URL·일반 사용자 거부 | 실제 Pages 응답의 JS 버전, 캐시 반영과 열린 탭 새로고침 |
| 승인된 집계 결과 또는 동등한 비개인 근거로 번호/행사 호환성 판단 | 운영 홈페이지·신청 닫힘·로그인 진입 화면 |
| preflight 통과, 백업 가용성·배포 담당자/권한·같은 신규 정적 산출물 확보 | 실제 운영 배포의 관찰 결과; 실패 시 후기 중단 유지 |

현재 앞 열의 Auth/Storage와 운영 호환성 확인이 남아 있어 **운영 적용 보류**다. 기존 취약점을 영구 유지해야 한다는 의미가 아니며, 증거가 확보되면 추가 기능·Phase 1-2·플랫폼 개편을 조건으로 붙이지 않고 아래 기존 배포 순서로 진행한다.

실행 순서는 **집계 승인·호환성 판정과 격리 통합 검증 → preflight → 신규 migration 한 파일 → 신규 public/ 배포 → postflight/화면·캐시 확인**이다. 정확한 DB 명령은 바로 위 “사용자용 정확한 적용 명령과 순서”의 preflight/migration/postflight/containment 명령을 사용한다. Cloudflare는 신규 public/ 산출물의 기존 승인된 배포 경로를 사용한다. 현재 Git push와 원격 배포가 금지되어 있어 이 작업에서 배포를 실행하거나 임의의 새 Cloudflare CLI 명령을 만들지 않았다. 배포 시에도 output=public/branch=main/redirect/header/Auth URL 설정을 바꾸지 않는다.

사용자 직접 확인 항목은 대상 프로젝트/role과 승인된 backup, 합성 환경의 Auth/Storage 결과, 집계 카운트 해석, 배포 권한과 후기 중단 시간, 실제 새 HTML/JS 버전 및 강력 새로고침, 홈페이지 신청 닫힘/관리자 로그인 진입이다. 운영 참가자 화면·사진·파일을 검증용으로 열거나 운영 테스트 신청·후기·업로드를 만들지 않는다. 로그인 후 업무 데이터 확인은 승인된 평상시 관리자 업무와 구분한다. 문제가 생기면 후기 재개를 멈추고 containment 또는 같은 안전 계약의 forward-fix를 사용한다. 구 View의 공개 grant/definer와 cleanup 공개 EXECUTE는 복구하지 않는다.

### youth-campus-dev 초기 준비 기록(원격 승인 전)

사용자가 독립 DEV 프로젝트를 생성했다. MCP `get_project`로 아래 두 ref와 상태를 각각 검증한 뒤 **SELECT catalog/config 조회만** 수행했다. 쓰기 작업은 하지 않았다. 사용자 보고로 운영 호환성 집계의 8개 카운트가 모두 0이다. 이번에 다시 실행하거나 운영 행을 조회하지 않았다. 현재 활성 selected 대상에 별도 전처리는 필요하지 않으나 미래 번호 형식·행사 관계의 증거로 확대 해석하지 않는다. 앞 절의 집계 승인 대기 설명은 사용자 실행 이전 기록이다.

| 구분 | PROD | DEV |
|---|---|---|
| 이름/ref | 기존 서비스 / `zvyjsibehrbpcmeztkln` | `youth-campus-dev` / `byxpuzwamddaemzdquwu` |
| 연결 | MCP ACTIVE_HEALTHY, PostgreSQL 17.6 | MCP ACTIVE_HEALTHY, PostgreSQL 17.12 |
| 상태 | 운영 6개 table/2개 View 유지, history 비어 있음 | public table 없음, history 비어 있음 |
| 기본 RLS | 기존 rls_auto_enable/ensure_rls | 더 최신의 identifier quoting 구현 존재. 덮어쓰지 않음 |
| 추가 준비 | 변경하지 않음 | pg_cron 미설치(1.6.4 설치 가능), application-files 없음 |

#### 검토할 파일 및 범위

- [`development/dev-baseline.sql`](../supabase/development/dev-baseline.sql): 현재 catalog로 만든 신규 DEV bootstrap. public 6개 table/110개 컬럼, PK/FK/CHECK 18개, index 26개, View 2개, 앱 함수 2개와 정책 20개를 재현한다. 기본 rls_auto_enable/ensure_rls는 보존한다. private identity sentinel과 application_open=false, private 10 MiB application-files bucket, 실제 DEV pg_cron/job을 추가한다. 운영 행/사진/계정/Storage object는 포함하지 않는다.
- 안전 차이: 취약한 원본 ALL/파괴 권한·공개 참가자 View 접근·cleanup 웹 EXECUTE를 복제하지 않는다. 원본 View 정의는 유지하되 invoker/웹 grant 철회, cleanup은 invoker/owner+service_role만 허용한다. 공개 application/review INSERT는 bootstrap에서 닫아 두고 Phase 1-1이 필요한 column allowlist를 부여한다. 원본 ACL 취약점 재현 실험은 이번 범위가 아니다. source RLS의 조건/role/명령과 기존 업무 데이터 contract는 보존한다.
- [`development/verify-baseline.sql`](../supabase/development/verify-baseline.sql): private sentinel, 기존 preflight와 column/constraint/index 수 및 공개 민감 경로 차단 확인.
- [`development/assert-dev.sql`](../supabase/development/assert-dev.sql), [`development/apply-phase1.sql`](../supabase/development/apply-phase1.sql): 추가 DB sentinel 검사와 기존 최종 migration 단일 파일 적용 순서. 최종 migration/과거 16개 SQL은 이번에 바꾸지 않았다.
- [`development/environment.json`](../supabase/development/environment.json): DEV ref/URL/현재 활성 publishable key, PROD deny ref, localhost 포트, migration SHA256. 비밀은 없다.
- [`development/dev-tools.py`](../supabase/development/dev-tools.py): prepare-public/serve/integration. 운영 config를 수정하지 않고 ignored 복사본에 DEV 설정만 적용한다. integration은 합성 Auth 계정과 행/PNG만 생성한다.
- [`tests/dev-safety-test.py`](../supabase/tests/dev-safety-test.py): remote 요청 없이 PROD/알 수 없는 ID·위장 URL·잘못된 key/header·redirect·미승인 write·migration hash 변경을 거부하는 검사 9개.

SQL 파일 단독으로 접속한 Supabase project ref를 인증할 수는 없다. 그러므로 모든 MCP 호출은 명시적 project_id를 사용하고, 쓰기 직전에 `get_project(id="byxpuzwamddaemzdquwu")`의 ref/name/status를 확인한다. 다른 ref이면 즉시 중단한다. baseline은 기존 public table이 있으면 중단하므로 현재 운영에 잘못 복사해도 bootstrap 첫 guard에서 막힌다. 후속 DEV apply는 private sentinel이 없으면 중단한다. 이 보조 guard를 project_id 검증의 대체물로 보지 않는다.

#### 승인 후 실행할 순서(현재 미실행)

1. 아래 변경 범위에 대해 사용자 승인을 받는다. DEV도 현재는 **SQL 적용/계정 생성/행 INSERT/업로드/cron 활성화가 미승인**이다. 준비 파일과 로컬 개발 복사본 생성만 완료했다.
2. MCP DEV 신원과 빈 public 상태를 다시 확인한다. `dev-baseline.sql` 내용을 DEV에 한 transaction으로 적용한다. 파일은 과거 migration replay가 아니며 기존 managed auth/storage/role을 생성·치환하지 않는다. pg_cron 설치나 기존 자동 RLS 권한에 플랫폼 오류가 발생하면 rollback 후 원인을 확인하며 guard를 무시하지 않는다.
3. DEV sentinel과 `verify-baseline.sql`의 SQL을 실행해 source metadata/preflight를 비교한다. MCP는 psql의 `\ir`를 지원하지 않으므로 include 대상 파일을 순서대로 읽고 매 호출에 같은 DEV ID를 검증한다. native psql 사용 시 wrapper가 include를 처리한다.
4. sentinel 검사 후 `20261130115736_phase1_1_access_privacy.sql` **한 파일만** DEV에 적용하고 postflight/advisor를 확인한다. DEV baseline/Phase 적용일·SQL hash·실행 도구를 기록하되 운영 migration history를 repair하지 않는다. 새 프로젝트이므로 DEV의 metadata-only baseline 기록을 첫 이력으로 관리한다. 원격 migration 이력 등록 도구를 사용할 경우에도 DEV ID를 검증한다.
5. 승인된 DEV Admin API secret을 로컬 환경 변수/숨김 입력으로 제공하고 integration 명령을 실행한다. DB 비밀번호를 채팅으로 받거나 Auth 시스템 table을 직접 INSERT하지 않는다. 실제 Auth Admin API에서 이메일 자동 확인된 합성 관리자/일반 계정을 각 1개 만든다. 초대/이메일 발송 흐름은 사용하지 않는다.
6. 실제 password 로그인, refresh 후 admin RPC 구분, 관리자 SELECT/PATCH/일정·participant UPSERT, 공개 최소 RPC, 개인정보 조회 차단, 익명 후기 INSERT/관리자 후기 조회, Storage 업로드/list/download/sign/URL 접근, 일반 사용자 거부, application_open=false 보존을 검증한다. 권한 검증에는 실제 사용자 JWT를 사용하고 server secret으로 대체하지 않는다.

```powershell
# 로컬 안전 검사와 DEV public 복사본: 원격 쓰기 없음
python supabase/tests/dev-safety-test.py
python supabase/development/dev-tools.py --project-id byxpuzwamddaemzdquwu prepare-public
python supabase/development/dev-tools.py --project-id byxpuzwamddaemzdquwu serve
# http://127.0.0.1:8081/ ; 현재는 DEV schema 미적용이므로 데이터 흐름 확인 전

# 아래는 SQL 적용·Auth 계정/합성 행/파일 생성 승인 후에만 실행
python supabase/development/dev-tools.py --project-id byxpuzwamddaemzdquwu integration --allow-dev-writes
```

`--allow-dev-writes`는 실수 방지 스위치이며 사용자 승인을 대체하지 않는다. `YOUTH_CAMPUS_DEV_SECRET_KEY` 환경 변수가 없으면 대화형 로컬 터미널에서만 숨김 입력한다. 비대화형 환경이면 오류로 중단한다. server secret은 브라우저에 전달하지 않는다. password/token/signed URL은 로그·Git·결과 파일에 기록하지 않으며 실제 사용자 인증에 필요한 값만 임시 브라우저 context에서 사용한다. 현대 secret은 apikey header, 사용자 JWT만 Authorization Bearer로 보낸다. legacy service-role JWT를 사용하는 경우 ref/role을 추가 검증한다. [Supabase API key 지침](https://supabase.com/docs/guides/api/api-keys)

각 실행은 합성 Auth 계정 2개·행사 2개·신청 2개·참가자 2개·후기 1개·1x1 PNG 1개를 새로 만들고 삭제하지 않는다. application_open은 처음과 끝에 false를 확인하고 테스트 중에도 true로 바꾸지 않는다. 기존 row/file을 건드리는 cleanup을 호출하지 않으며 cron 대상인 만료 rejected fixture도 생성하지 않는다. 실제 DEV cron은 bootstrap 승인 범위에 포함되며 이후 DEV 데이터에만 작동한다. 실패 시 일부 합성 fixture가 남을 수 있으므로 그 결과를 성공으로 기록하지 않는다. 향후 정리는 별도 검토/승인으로 수행한다.

#### 현재 검증 결과와 남은 승인

MCP 연결/DEV 초기 상태/PROD metadata 조회와 오프라인 안전 검사 9개는 완료했다. `.cache/youth-campus-dev/public/`을 생성했고 원본 운영 config가 바뀌지 않았음을 hash로 확인했다. 개발 복사본의 네 진입점 HTTP 200을 확인했으며 JS를 실행하거나 API를 호출한 검증은 아니다. baseline은 metadata 대비 table/constraint/index/policy 수와 시스템 schema 제외를 정적으로 확인했다. baseline SQL·실제 Auth/Storage integration은 **아직 실행하지 않았다**. Docker/로컬 PostgreSQL stub 테스트 결과를 원격 통합 성공으로 표시하지 않는다. PostgreSQL 17.6↔17.12 및 자동 RLS 구현 차이는 남아 있으므로 DEV postflight와 advisor를 실제 적용 후 확인해야 한다.

필요한 승인은 **DEV baseline(6개 table/정책·함수·bucket·pg_cron job·sentinel) 적용 → 기존 Phase 1-1 적용 → 합성 계정/행/파일 통합 테스트 생성**의 범위다. 운영 DB/Storage/Auth/Cloudflare 변경은 포함하지 않는다. 사용자는 DEV server secret을 채팅 대신 로컬로만 설정하면 되고 MCP 적용에는 DB 비밀번호 제공이 필요하지 않다. 기존 UI/서비스 기획/Phase 1-2/운영 public 설정/Git commit·push는 변경하지 않았다.

### 승인 후 실제 DEV 구축·통합 검증

최신 상태: 2026-12-01 00:07 KST(2026-11-30 UTC), DEV 구축과 실제 통합 검증 완료. 앞 절의 Auth/Storage 미검증·즉시 적용 보류는 DEV 구축 전 판단이며 아래 결과로 갱신한다. 운영 적용은 여전히 별도 승인 대상이다.

사용자가 DEV 원격 작업을 명시적으로 승인했다. 모든 MCP 호출에 `project_id=byxpuzwamddaemzdquwu`를 지정하고 쓰기 직전 `get_project`의 ref/name/ACTIVE_HEALTHY를 확인했다. 이번 실행에서 PROD에는 요청을 보내지 않았다. 운영 호환성 집계는 사용자가 실행한 8개 카운트 0이라는 기존 보고를 사용했다.

| 단계 | 실제 결과 |
|---|---|
| 최초 상태 | public table/View 0개, private sentinel·application-files·pg_cron 없음, platform ensure_rls 존재 |
| DEV baseline | `development/dev-baseline.sql`을 MCP apply_migration으로 적용. history `20261130144608 youth_campus_dev_baseline` |
| 구조/ACL 검증 | table 6 / column 110 / constraint 18 / index 26 / View 2 / 정책 20. 저장된 운영 metadata와 110개 컬럼 type/null/default, 18개 제약 정의/validated, 26개 index 정의 일치 확인(기존 dropped-column ordinal gap만 제외). 민감 View와 cleanup 웹 권한 차단 확인 |
| Storage/cron | private application-files, 10 MiB, MIME 제한 없음; storage.objects RLS=true. postgres의 활성 `20 3 * * *` cleanup job. 수동 삭제 함수 호출 없음 |
| preflight | 기존 preflight와 verify-baseline guard 모두 통과. psql include만 펼쳐 MCP로 실행; 보안 guard 제거·정책 완화 없음 |
| Phase 1-1 | 최종 migration 한 파일을 변경 없이 적용. history `20261130144729 phase1_1_access_privacy` |
| postflight | 전체 guard/column ACL/PUBLIC·상속 effective privilege 검증 통과 |
| 실제 Auth | Admin API로 합성 계정 생성, 두 역할의 password 로그인·refresh 및 갱신 후 관리자 판별 통과 |
| 실제 PostgREST | 관리자 신청 SELECT/PATCH, 일정 생성/수정, participant UPSERT 및 기존 UI 3-field UPSERT 통과. anon/일반 사용자 민감 View·신청 조회 차단, 관리자 전용 컬럼 INSERT 차단, 일반 UPDATE 0행. 공개 RPC 최소 필드·비활성 행사 차단, 익명 후기 INSERT/관리자 조회 통과 |
| 실제 Storage | 관리자 JWT upload/list/download/sign/signed URL 파일 접근 통과. anon/일반 JWT 직접 조회·list·upload·sign 거부 확인 |
| 실제 브라우저 | Chrome·실제 SDK·실제 DEV API로 홈페이지/직접 hash 신청 닫힘, 익명 후기 제출, 일반 로그인 후 관리자 화면 거부, 관리자 로그인·상태 저장·participant UPSERT, refresh 후 관리자/Storage download·signed URL, 후기 2건/상호 매칭 1쌍, 420px 가로 overflow 없음, 로그아웃 통과. runtime error 0 / 타 Supabase origin 요청 0 |
| 오프라인 안전 검사 | 변경된 도구의 9개 검사와 Python/Node 구문 검사 통과. 기존 PG/PostgREST/JS/mock 브라우저 전체 suite는 반복하지 않음 |

최종 migration SHA256은 `11bf7be28f35811f0327207d60db3cd8ebb820d185df150b2c76264b84cf8716`이며 DEV baseline이나 과거 16개 SQL을 운영에 실행하지 않는다. 최초 baseline의 의도적 안전 차이(좁은 GRANT·비공개 View·cleanup 차단)는 앞 절과 같다. 그 외 PostgreSQL 17.6(PROD)/17.12(DEV), 최신 platform rls_auto_enable의 identifier quoting, DEV sentinel·합성 fixture·독립 Auth/Storage/project key 및 DEV migration history가 다르다. Auth/Storage 시스템 스키마는 치환하지 않았다.

Security Advisor: ERROR 0개. [anon definer 경고](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable) 1건은 공개 최소 projection RPC, [authenticated definer 경고](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable) 2건은 해당 RPC와 관리자 판별 함수다. 기능에 필요한 의도된 예외이며 고정 search_path/정적 조회/최소 EXECUTE/내부 관리자 검사를 확인했다. [RLS 정책 없음 INFO](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy) 1건은 웹 schema/grant가 없는 private sentinel의 deny-all 상태다. 경고를 없애려고 권한·정책을 바꾸지 않았다.

실패 기록: `09396d613920`은 테스트가 필수 traffic_source select를 채우지 않아 중단했다. `c17967fe64aa`와 진단을 보강한 `023477a89846`은 기본 “대기중만” 필터에서 selected fixture를 찾다가 중단했다. 필수 select와 기존 선정 필터 선택을 테스트 스크립트에 반영한 최종 실행 `81ea27e6f528`은 12개 API/브라우저 검사 그룹 모두 통과했다. 제품 코드·보안 정책·migration guard를 변경해 통과시킨 것이 아니다. 이전에 통과한 API 검사는 새 브라우저 fixture 준비와 자동 정리를 포함하는 재실행에서 함께 확인했으며 기존 로컬 전체 suite는 반복하지 않았다.

4개 실행의 Auth 계정 총 8개·admin allowlist 4개·PNG 4개를 실제 API로 정리하고 부재를 확인했다. 실패한 3개 실행의 합성 DB 행(행사 6/신청 6/참가자 6/후기 5)은 private DEV sentinel, 정확한 UUID·실행 ID·합성 payload·의존 행 검사를 거쳐 transaction으로 정리했다. 한 정리 시도는 브라우저 자동 입력의 합성 이름이 fallback 값인 것을 감지하여 guard에서 중단·rollback되었다. 이름 원문을 출력하지 않고 정확한 합성 event/payload/participant FK 조합을 count로 확인한 후 해당 실행만 정리했다. DB 보안 guard는 변경하지 않았다.

향후 개발용으로 **성공 실행 `81ea27e6f528`의 행사 2/신청 2/참가자 2/후기 2만** 유지한다. 신청 payload의 `synthetic_run`, 행사 제목/date text의 실행 ID와 결과 파일의 UUID 목록으로 구분한다. 운영 데이터는 포함하지 않는다. 테스트 계정·allowlist·Storage object는 최종 count 0이다. 마지막 postflight도 다시 통과했고 application_open=false, 활성 cron 1개를 확인했다. 지속 사용하는 개발자 계정은 별도 onboarding으로 관리하며 테스트 자격 증명을 보관하지 않는다.

사용자 JWT로 권한을 검증했으며 server secret은 계정·합성 fixture 준비/정리에만 사용했다. 테스트 결과 파일은 `.cache/youth-campus-dev/results/`에 비밀 없이 저장한다. 자격 증명은 로컬 숨김 입력/메모리와 브라우저 자식 stdin만 거치며 server secret은 Node/Chrome 환경에 상속하지 않는다. GUI helper는 성공 후 종료했고 메모리 자격 증명 폐기를 확인했다. 결과에 password/JWT/refresh token/signed URL을 남기지 않는다. signed URL은 관리자만 생성했으며 발급된 60초 URL의 파일 접근을 별도로 확인했다. cleanup 함수는 호출하지 않고 anon/authenticated effective EXECUTE=false, service_role=true를 metadata로 검증했다.

재실행은 기존 승인 범위 내 DEV에서 다음과 같이 한다. baseline은 이미 적용했으므로 재실행하지 않는다.

```powershell
python supabase/development/dev-tools.py --project-id byxpuzwamddaemzdquwu prepare-public
# 실제 Auth/PostgREST/Storage; terminal getpass 또는 로컬 환경 변수
python supabase/development/dev-tools.py --project-id byxpuzwamddaemzdquwu integration --allow-dev-writes --cleanup-transient
# 기존 로컬 Playwright/Chrome 및 SDK 캐시가 준비된 경우 브라우저 포함
python supabase/development/dev-tools.py --project-id byxpuzwamddaemzdquwu integration --allow-dev-writes --browser --cleanup-transient
```

브라우저 도구 `development/browser-integration.cjs`는 개발 public 복사본을 임시 localhost 포트에서 제공하고 실제 DEV Auth/REST/Storage에 연결한다. Supabase 응답을 mock하지 않으며 다른 Supabase origin 접근은 실패로 처리한다. 로컬 `.cache/youth-campus-dev/browser-runtime.json`의 `nodeExecutable/playwrightCorePath/browserExecutable` 또는 `YOUTH_CAMPUS_NODE/PLAYWRIGHT_CORE_PATH/BROWSER_EXECUTABLE` 환경 변수로 기존 설치 경로를 지정한다. 이 경로 설정에는 비밀이 없다. 실제 CDN SDK 2.119.2를 ignored `vendor/supabase.min.js`로 캐시했고 SHA256은 `8c186ccd56334231c9132b3f299aff6d4cead2165ab5c0cfe81a812cff7a4ef4`다. SDK 캐시는 브라우저 라이브러리 원본 제공만 대체하며 API 테스트를 대체하지 않는다. 개발 복사본 config는 localhost에서만 실행되고 원본 운영 config hash는 유지한다.

다른 개발 PC의 SDK 캐시는 아래처럼 고정 버전으로 준비한다. 기존 설치된 Node/Playwright/Chrome의 절대 경로를 위 환경 변수에 설정하고 browser flag를 사용한다. 이 프로젝트에 npm 의존성이나 runtime을 추가하지 않는다. 브라우저 runner도 SDK hash가 다르면 중단한다.

```powershell
New-Item -ItemType Directory -Force .cache/youth-campus-dev/vendor | Out-Null
Invoke-WebRequest 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.119.2' -OutFile .cache/youth-campus-dev/vendor/supabase.min.js
Get-FileHash .cache/youth-campus-dev/vendor/supabase.min.js -Algorithm SHA256
```

운영 적용 순서·정확한 psql 명령은 같은 10절의 “사용자용 정확한 적용 명령과 순서”를 사용한다. 별도 운영 승인 → 최신 metadata/preflight 및 backup 확인 → 후기 일시 중단 → 신규 migration 한 파일 → 동일 검증본 `public/`의 기존 Cloudflare 배포 경로 → postflight/advisor → 새 HTML/버전 JS·열린 탭 새로고침·신청 닫힘 확인 순서다. 잘못된 공개 RPC는 containment로 닫고, 관리자 권한 오류는 격리 검증된 최소 forward-fix로 해결한다. 구 민감 View 공개 grant/definer 또는 cleanup 공개 EXECUTE를 복구하지 않는다.

psql 직접 적용은 Supabase migration history에 자동 등록하지 않는다. 운영에는 DEV history를 복사하거나 과거 16개 SQL의 이력을 repair하지 않는다. 운영 적용 승인 시 해당 파일/hash·실행 시간·pre/postflight 근거를 기록한다. 단계별 명령의 종료 코드가 0인 것을 확인한 뒤 다음 단계로 진행한다. DEV baseline/fixture/apply-phase1 wrapper나 `supabase db push`는 운영에 사용하지 않는다. Cloudflare의 기존 배포 권한/Preview/실제 cache는 이번에 확인하지 못했으므로 새 CLI 배포 명령을 추정하지 않는다.

**판단: Phase 1-1은 운영 적용을 위한 기술 검증을 완료했다. 남은 필수 기술 차단 문제는 발견하지 못했으며 별도 운영 승인 후 적용 가능하다.** 운영 Preview/실제 CDN 캐시·열린 탭, 운영 적용 후 advisor, 운영 cron 실제 삭제 결과·Storage lifecycle, 미래 데이터 호환성은 DEV 성공으로 대신하지 않는다. 메일 발송/초대·비밀번호 재설정·MFA 및 후기 본인 인증은 이번 범위 밖이며 Phase 1-2를 구현하지 않았다. 운영 적용 전 필수는 별도 승인·최신 preflight·backup/배포 권한·후기 중단 창이고, 운영 적용 후 확인할 사항은 postflight/advisor/정적 배포·캐시·신청 닫힘이다. 참가자 본인 인증 미구현과 공개 후기 위조 위험은 기존 Phase 1-2 잔여 위험이며 신청 재개 승인이 아니다.

### Production 승인 후 사전 점검(2026-12-01 KST, 백업 확인 대기)

사용자가 Production `zvyjsibehrbpcmeztkln`의 Phase 1-1 한 파일 적용과 성공 후 commit/push·기존 Cloudflare 배포를 승인했다. **백업·복구 가능 여부에 문제가 있으면 운영 변경을 시작하지 말라는 조건**을 함께 지정했다. 현재는 아래 읽기 전용 준비까지만 수행했으며 운영 SQL 적용·Git commit/push·Cloudflare 변경은 하지 않았다.

- `get_project`로 PROD와 DEV `byxpuzwamddaemzdquwu`의 ref/name/ACTIVE_HEALTHY를 각각 재확인했다.
- 최종 파일 SHA256 `11bf7be28f35811f0327207d60db3cd8ebb820d185df150b2c76264b84cf8716`이 일치한다. DEV migration history `20261130144729`에 저장된 SQL 원문과 운영 적용 파일도 줄바꿈 정규화 후 정확히 일치했다. 최종 migration은 수정하지 않았다.
- 운영 preflight를 READ ONLY로 실행해 통과했다. application_open=false, 4개 신청 차단 RESTRICTIVE 정책의 역할/조건, 기존 관리자 정책·Storage RLS·owner·함수/View·cron 전제조건을 guard로 확인했다. 운영 migration history는 여전히 빈 목록이다. 과거 SQL이나 DEV SQL을 운영에 적용하지 않았다.
- Git main HEAD는 `7ddf63a`이며 Phase 관련 변경이 미커밋 상태다. 공개 프런트 변경 5개 파일의 diff를 검토했고 운영 Supabase config는 변경되지 않았다. public/ 전체 텍스트 자산에서 DEV project ref·server secret 혼입 0건을 확인했다. 개발 실제 연결 설정·secret·cache를 배포/commit에 포함하지 않는 최종 index 검토는 DB 적용 전에 확정해야 한다.
- 사용자 데스크톱 자격 증명으로 GitHub 인증과 `git push --dry-run origin HEAD:main`이 성공했다. 실제 push는 하지 않았다. 기존 HEAD의 Cloudflare Pages check는 success이며 production canonical URL `https://youth-campus.pages.dev/`의 기존 홈페이지 HTML 200을 확인했다. 배포별 Preview URL은 Cloudflare Access 로그인으로 보호되어 있다. 기본 Python User-Agent의 초기 GET 403은 브라우저 User-Agent로 재확인하여 구분했고, 이를 배포 장애 또는 최종 배포 통과로 기록하지 않는다.
- 적용 전 Security Advisor: View SECURITY DEFINER ERROR 2건, anon definer WARN 2건(cleanup/rls_auto_enable), authenticated definer WARN 3건(cleanup/rls_auto_enable/is_application_admin), leaked password protection WARN 1건. 적용하지 않았으므로 변경 후 결과는 아직 없다.

필수 잔여 조건은 **정상 운영 데이터 백업의 시각·상태와 복구 가능 여부**다. 사용자가 Production은 Free 요금제이며 자동 백업이 없다고 확인했다. 수동 백업 준비만 승인했고 실제 데이터 내보내기는 경로·범위 보고 후 별도 승인 대상으로 지정했다. schema/ACL metadata snapshot이나 DEV 합성 fixture를 운영 데이터 백업으로 간주하지 않는다. 실제 고객 데이터를 조회/export하거나 과금·backup 설정을 임의 변경하지 않았다. 아래 수동 백업과 복구 검증 조건을 충족하기 전에는 운영 마이그레이션을 시작하지 않는다.

### 수동 백업·복구 준비(2026-12-01 KST, 실제 export 미승인)

#### 확인한 도구와 대상

- MCP로 Production ref `zvyjsibehrbpcmeztkln` / ACTIVE_HEALTHY / PostgreSQL 17.6을 재확인했다. DEV `byxpuzwamddaemzdquwu`는 백업·복구 대상으로 사용하지 않는다.
- PATH와 일반 설치 경로에서 도구를 찾지 못해 [PostgreSQL 공식 Windows 안내](https://www.postgresql.org/download/windows/)가 연결하는 EDB ZIP의 **클라이언트만** ignored `.cache/phase1-1-tools/pg17-client/pgsql/bin/`에 준비했다. Docker/WSL/전역 PATH/서비스/서버 설치는 사용하거나 변경하지 않았다.
- `pg_dump`, `pg_restore`, `pg_dumpall`, `psql`의 `--version`은 모두 **17.12**이며 필요한 옵션은 `--help`로 확인했다. 운영 17.6과 같은 major 17의 더 최신 client다. DB 접속·실제 dump·복구 시험을 실행한 결과는 아니다.
- ZIP: `https://get.enterprisedb.com/postgresql/postgresql-17.12-2-windows-x64-binaries.zip`. [공식 SHA256](https://get.enterprisedb.com/postgresql/postgresql-17.12-2-windows-x64-binaries.zip.sha256) `520c8c6f19abb3b31fa83ec5e486e2f769eedd7593d94e60a7cda8a5bfb4df91`과 다운로드 파일의 hash 일치를 확인했다. 이 ZIP은 DB 백업이 아니다.

#### 승인 요청 경로·범위

제안하는 실제 백업 디렉터리는 **`C:\Users\chlrb\SupabaseBackups\zvyjsibehrbpcmeztkln\20261201-phase1-1-pre\`**다. repository/public/.cache/Desktop/OneDrive 밖의 경로이며 아직 생성하지 않았다. 사용자가 경로와 아래 범위를 승인한 뒤에만 만든다. 실행 전 부모 경로의 junction/symlink와 동기화 여부, 충분한 디스크 공간을 확인하고 사용자+SYSTEM만 읽는 NTFS ACL을 적용한다. 로컬 디스크 또는 보안 컨테이너의 암호화도 확인한다. custom dump의 압축은 암호화가 아니다.

| 산출물 | 제안 범위 / 한계 |
|---|---|
| `production-pre-phase1-1.dump` | `pg_dump -Fc`의 전체 DB 논리 archive. 접근 가능한 비시스템 schema의 정의와 데이터, 함수/View/일반·event trigger/PK/FK/CHECK/index/RLS/GRANT/default ACL/sequence 등을 보존한다. public 6개 업무 table의 기존 행이 포함된다. 실제 archive TOC에서 포함 여부를 확인해야 하며 extension 소유 객체·플랫폼 내부 접근 제한은 성공을 가정하지 않는다 |
| Auth DB 데이터 | 전체 archive에 포함되는 auth 사용자·비밀번호 해시·세션·인증 데이터도 **민감 백업 범위**다. Supabase Auth 서비스 설정/SMTP/provider/redirect/API key·서명·암호화 root key의 보존·재사용을 보장하지 않는다. 값을 별도로 조회하거나 채팅에 받지 않는다 |
| `roles-no-passwords.sql` | `pg_dumpall --roles-only --no-role-passwords`의 role 정의/멤버십 참고 자료. DB role 비밀번호·해시는 제외한다. Auth 사용자 비밀번호 해시와는 다른 개념이다. reserved/platform role을 운영 또는 새 Supabase에 일괄 실행하는 복구 스크립트로 사용하지 않는다 |
| `platform-config.json` | 신규 [backup-config.sql](../supabase/verification/phase1-1-backup-config.sql)의 읽기 전용 extension/version, role flag/membership, event trigger/function 정의, application-files bucket 설정·Storage 정책/ACL, cron job 원문·owner/schedule/active 및 timezone 설정. cron command에 secret이 있을 수 있으므로 외부 비공개 경로에만 출력한다. 사용자 행·Auth 사용자 행·사진 원본·root key를 조회하는 SQL은 아니다 |
| Storage | DB archive에는 포함된 bucket/object **메타데이터와 정책**만 보관된다. 실제 사진·증빙 파일 byte는 **포함하지 않고 조회·다운로드하지 않는다**. Storage 파일까지의 재해복구는 별도 보관/승인 없이는 미완료다. 이번 Phase 1-1은 기존 파일을 변경·삭제하지 않는다 |
| cron / platform | cron job은 명시적 config 파일로 보관한다. extension 라이브러리·shared_preload/server GUC·외부 서비스·job 실행 이력·외부 자격 증명·PITR/WAL을 이 archive 하나로 복원한다고 보지 않는다. 스케줄을 변경하거나 삭제 함수를 호출하지 않는다 |
| 기타 | Vault/컬럼 암호화가 사용되면 ciphertext dump만으로 복구되지 않을 수 있다. 사용 여부·root key 이관은 미검증이며 별도 보안 절차 대상이다. Supabase 관리 auth/storage schema를 raw dump로 덮어쓰지 않는다. Cloudflare/Git/DEV/채팅/외부 업로드 서비스에 파일을 올리지 않는다 |

원본 archive에는 **보안 개선 전 ACL도 보존**된다. 이는 복구 근거이며 취약 View grant·cleanup EXECUTE를 운영에 되살리는 rollback 절차가 아니다. 민감 payload·사진 경로·인증 데이터·schema/function/cron 정의와 원시 오류 로그도 모두 비공개로 취급한다. 파일 내용/TOC/오류 원문을 모델·채팅·일반 CI 로그에 출력하지 않는다.

#### 승인 후 백업 생성 명령(현재 미실행)

다음은 **경로·전체 DB/Auth 데이터 포함 범위에 대한 별도 승인 후**, 사용자 로컬 PowerShell에서 실행할 명령이다. 아직 실행 승인이 아니다. 먼저 Dashboard Connect에서 Production direct host 또는 **session** pooler(5432)의 host/user를 확인한다. transaction pooler(6543)는 사용하지 않는다. 아래 기본값은 확인된 Production direct host다. IPv6가 안 되면 승인된 session pooler host와 `postgres.zvyjsibehrbpcmeztkln` user로만 바꾸고 대상을 다시 확인한다. 서버 비밀번호를 URL/명령 인자에 넣거나 기억하지 못하는 비밀번호를 임의 reset하지 않는다.

TLS CA 파일은 해당 Connect/SSL 설정에 맞는 신뢰 인증서를 별도로 준비한다. 예시 `sslmode=verify-full` 검증이 안 되면 인증서/연결을 확인하며 검증을 끄지 않는다. DDL·권한·job 설정 변경을 백업 작업 동안 다른 운영자가 수행하지 않도록 조율한다. DB archive의 행은 한 snapshot으로 수집되지만 role/config 별도 파일까지 같은 snapshot이라는 보장은 없다.

```powershell
# Repository root, after separate export approval. No password in this text.
$phasePgBin = Join-Path (Get-Location) '.cache/phase1-1-tools/pg17-client/pgsql/bin'
$phaseBackupDir = 'C:\Users\chlrb\SupabaseBackups\zvyjsibehrbpcmeztkln\20261201-phase1-1-pre'
$phaseCa = 'C:/Users/chlrb/SupabaseBackups/zvyjsibehrbpcmeztkln/prod-root.crt'
$phaseConn = "host=db.zvyjsibehrbpcmeztkln.supabase.co port=5432 user=postgres dbname=postgres sslmode=verify-full sslrootcert=$phaseCa connect_timeout=15"
$phaseRepo = (Resolve-Path '.').Path.TrimEnd('\')
$phaseResolved = [IO.Path]::GetFullPath($phaseBackupDir)
if ($phaseResolved.Equals($phaseRepo,[StringComparison]::OrdinalIgnoreCase) -or
    $phaseResolved.StartsWith($phaseRepo+'\',[StringComparison]::OrdinalIgnoreCase)) {
    throw 'Backup directory must be outside the repository'
}
# Check all existing ancestors before creating a new private directory.
$phaseProbe = $phaseResolved
while ($phaseProbe) {
    if (Test-Path -LiteralPath $phaseProbe) {
        if ((Get-Item -LiteralPath $phaseProbe -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Reparse point in backup path; review the actual target first'
        }
    }
    $phaseProbe = Split-Path -Path $phaseProbe -Parent
}
if (Test-Path -LiteralPath $phaseBackupDir) { throw 'Do not overwrite an existing backup directory' }
if (-not (Test-Path -LiteralPath $phaseCa)) { throw 'Trusted Production TLS certificate required' }
if (Test-Path Env:PGPASSWORD) { throw 'Use a fresh terminal without an existing PGPASSWORD' }
if (Test-Path Env:PGHOSTADDR) { throw 'Unexpected libpq host override' }
if (Test-Path Env:PGSERVICE) { throw 'Unexpected libpq service override' }

# Check free space, disk encryption and absence of automatic syncing first.
New-Item -ItemType Directory -Path $phaseBackupDir -ErrorAction Stop | Out-Null
$phaseSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
icacls $phaseBackupDir /inheritance:r /grant:r "*${phaseSid}:(OI)(CI)F" '*S-1-5-18:(OI)(CI)F' | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Private backup ACL failed; do not export' }
$phaseAcl = Get-Acl -LiteralPath $phaseBackupDir
if (-not $phaseAcl.AreAccessRulesProtected) { throw 'Backup ACL still inherits permissions' }
foreach ($phaseRule in $phaseAcl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
    if ($phaseRule.AccessControlType -eq 'Allow' -and $phaseRule.IdentityReference.Value -notin @($phaseSid,'S-1-5-18')) {
        throw 'Unexpected principal can access the backup directory'
    }
}

$phasePartial = Join-Path $phaseBackupDir 'production-pre-phase1-1.partial.dump'
$phaseSecret = Read-Host 'Production DB password (hidden, local only)' -AsSecureString
$phaseSecretPtr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($phaseSecret)
try {
    # In-memory libpq password only; no password argument/file/log.
    $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($phaseSecretPtr)
    & "$phasePgBin/pg_dump.exe" -w --dbname $phaseConn --format=custom --quote-all-identifiers --lock-wait-timeout=5s --file $phasePartial 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'Dump failed; raw diagnostics are not logged' }
    & "$phasePgBin/pg_dumpall.exe" -w --dbname $phaseConn --database postgres --roles-only --no-role-passwords --quote-all-identifiers --file (Join-Path $phaseBackupDir 'roles-no-passwords.sql') 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'Role inventory failed; backup set is incomplete' }
    & "$phasePgBin/psql.exe" -X -q -A -t -w --dbname $phaseConn -v ON_ERROR_STOP=1 --file supabase/verification/phase1-1-backup-config.sql --output (Join-Path $phaseBackupDir 'platform-config.json') 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'Platform configuration capture failed' }
}
finally {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($phaseSecretPtr)
    $phaseSecret.Dispose()
}
```

오류나 접근 거부가 발생하면 부분 archive를 정상 백업으로 처리하지 않는다. 테이블/schema를 임의 제외하거나 `--enable-row-security`로 일부 행만 받아 통과시키지 않고, Supabase 권한·버전·대체 범위를 먼저 검토한다. native `pg_dump`에는 CLI의 Supabase 전용 필터링/관리 객체 처리가 없기 때문에 모든 내부 schema의 성공과 타 프로젝트 재생성을 보장하지 않는다. 실제 파일을 생성하지 않은 현재 단계에서는 어느 managed schema가 제한될지 단정하지 않는다.

#### 무결성 확인 명령과 판정

위 export가 종료 코드 0으로 끝난 후 같은 비공개 경로에서만 실행한다. 다음은 파일 읽기·archive 해독 검사이며 **DB 연결·실제 restore를 하지 않는다**.

```powershell
& "$phasePgBin/pg_restore.exe" --list --file (Join-Path $phaseBackupDir 'archive.private.toc') $phasePartial 2>$null
if ($LASTEXITCODE -ne 0) { throw 'Archive TOC validation failed' }
& "$phasePgBin/pg_restore.exe" --exit-on-error --file NUL $phasePartial 2>$null
if ($LASTEXITCODE -ne 0) { throw 'Full archive read/decompression failed' }
$phaseConfig = Get-Content -LiteralPath (Join-Path $phaseBackupDir 'platform-config.json') -Raw | ConvertFrom-Json
if ($phaseConfig.expected_project_ref -ne 'zvyjsibehrbpcmeztkln') { throw 'Source configuration mismatch' }
if ((Get-Item -LiteralPath $phasePartial).Length -le 0) { throw 'Empty archive' }
$phaseFinal = Join-Path $phaseBackupDir 'production-pre-phase1-1.dump'
Move-Item -LiteralPath $phasePartial -Destination $phaseFinal -ErrorAction Stop
$phaseFiles = @($phaseFinal,(Join-Path $phaseBackupDir 'roles-no-passwords.sql'),(Join-Path $phaseBackupDir 'platform-config.json'))
$phaseHashes = foreach ($phaseFile in $phaseFiles) {
    $phaseItem = Get-Item -LiteralPath $phaseFile
    [pscustomobject]@{ file=$phaseItem.Name; bytes=$phaseItem.Length; sha256=(Get-FileHash -LiteralPath $phaseFile -Algorithm SHA256).Hash }
}
$phaseHashes | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $phaseBackupDir 'sha256-manifest.json') -Encoding UTF8
# Report only exit codes, file sizes and hashes; never print backup contents.
```

- TOC의 public 6개 TABLE DATA, 제약/index, 두 View, 세 기존 앱 함수, 정책·ACL·sequence와 필요한 event trigger 항목을 **로컬에서만** 검토한다. extension 소유 항목 등 TOC에 직접 안 나타나는 객체는 명시적 config·설치된 dependency와 대조한다. 누락을 이름/숫자 검사만으로 무시하지 않는다.
- SHA256은 보관 후 변경/손상 탐지 근거다. 파일 수/크기·TOC·전 스트림 읽기 통과는 실제 복구 성공의 증거가 아니다. archive를 새 Supabase에 그대로 실행해도 된다는 의미도 아니다.
- 별도 승인된 비공개 복구 검증 환경이 필요하다. **현재 DEV 프로젝트에는 운영 archive/행/Auth/사진을 복원하지 않는다.** 운영 원본·기존 Storage 원본도 검증용으로 수정하지 않는다.

#### 복구 절차(현재 미실행, 자동 운영 rollback 아님)

1. export 완료 상태·원본 ref·버전·hash manifest를 확인한다. 승인받은 복구 검증 전용 환경을 네트워크/API에서 격리하고 스케줄러가 실제 job을 실행하지 않게 한다. 백업을 일반 개발 환경으로 복사하지 않는다.
2. 대상 PostgreSQL 17, 필요한 extension 버전·플랫폼 role·Auth/Storage 서비스 schema와 소유자를 준비·대조한다. 현재 준비한 것은 Windows **client뿐**이다. Windows 기본 PostgreSQL만으로 Supabase의 pg_cron/플랫폼 확장·서비스가 완전히 재현된다고 보지 않는다. 적합한 보호된 복구 환경이 없으면 실제 restore 검증은 보류한다. Docker/WSL 설치나 별도 프로젝트 생성은 이번에 하지 않았다.
3. raw role SQL/TOC를 로컬에서 검토하여 필요한 custom role과 application 객체·데이터만 승인된 복구 목록으로 만든다. reserved role·managed auth/storage DDL·cron job을 일괄 덮어쓰거나 실행하지 않는다. 이 의존성 검토 없이 `--no-owner`/`--no-acl`로 복구 성공을 가장하지 않는다. Auth/Storage 데이터 복구는 플랫폼 버전/소유권·암호화 키·trigger 동작을 별도로 확인해야 한다.
4. 검토된 목록을 사용하여 다음 형태로 **복구 전용 localhost DB에만**, 별도 복구 승인 후 실행한다. `--clean/--create`는 사용하지 않는다. 실패하면 단일 transaction을 rollback하고 원인을 확인한다. `roles-no-passwords.sql` 원문이나 전체 archive를 운영/DEV에 실행하지 않는다.

```powershell
# EXAMPLE ONLY: target must be a separately approved, isolated recovery DB.
# Necessary platform dependencies/roles and the reviewed TOC must exist first.
$phaseDrConn = 'host=127.0.0.1 port=55432 user=postgres dbname=youth_campus_recovery_check'
& "$phasePgBin/pg_restore.exe" --dbname $phaseDrConn -W --single-transaction --exit-on-error --use-list (Join-Path $phaseBackupDir 'restore-reviewed.private.list') $phaseFinal
if ($LASTEXITCODE -ne 0) { throw 'Restore failed; do not mark the backup recoverable' }
```

5. 복구 검증은 실제 개인정보 SELECT 없이 table·제약·index·함수/View·trigger·RLS·table/column GRANT·owner·역할 의존과 FK 무결성, 업무 table/Auth/Storage metadata의 집계·sequence 상태를 비교한다. source와 restore의 행 수를 비교할 때 live DB의 후속 변경과 backup snapshot 시점 차이를 구분한다. 동일 snapshot 근거 없이 수치 차이를 누락 또는 성공으로 단정하지 않는다. 원문 행/사진/인증 해시는 출력하지 않는다. Auth 서비스 로그인/Storage 원본 파일까지 복구되었다고 확대 보고하지 않는다.
6. archive의 취약한 과거 권한은 비공개 격리 환경에서만 취급하고, 서비스 공개 전 검증된 Phase 1-1 이상의 안전한 ACL을 적용·검증한다. 운영에서 단순 권한 오류가 발생한 경우에는 이 data restore를 사용하지 않고 기존 containment/최소 forward-fix를 사용한다. 실제 데이터 재해복구는 검증된 데이터 범위·시점·대상에 대한 별도 승인 후 진행한다.

**현재 판정:** native client 실행·공식 package 무결성, 준비한 PowerShell 3개 코드 블록의 AST 구문 검사를 통과했다. 보조 config SQL의 SELECT는 운영 MCP의 READ ONLY transaction에서 PREPARE/DEALLOCATE/ROLLBACK으로 구문·객체 참조만 확인했고 EXECUTE하지 않았다. 실제 config 결과나 고객 행은 반환하지 않았으며 파일의 source guard 실행까지 통과했다고 보고하지 않는다. 외부 백업 디렉터리 생성·TLS/DB 비밀번호 입력·native DB 접속·운영 export·archive 검사·실제 restore는 모두 미실행이다. 경로/범위 승인, TLS/연결·디스크/보호 상태 확인 → 수동 백업 생성 → 파일 무결성 검사 → 승인된 보호 환경의 실제 복구 검증·한계 확인이 끝나기 전에는 운영 마이그레이션을 적용하지 않는다. Git commit/push와 Cloudflare 배포도 아직 하지 않았다.

근거: [pg_dump](https://www.postgresql.org/docs/17/app-pgdump.html), [pg_dumpall](https://www.postgresql.org/docs/17/app-pg-dumpall.html), [pg_restore](https://www.postgresql.org/docs/17/app-pgrestore.html), [Supabase 백업 범위](https://supabase.com/docs/guides/platform/backups), [managed schema·서비스 복구 주의사항](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore).

### 승인된 Production 수동 백업 결과(2026-12-01 KST)

사용자가 Production `zvyjsibehrbpcmeztkln`의 DB 전체/Auth 인증 데이터/role/cron·Storage DB 설정 백업 및 로컬 archive 검사를 **아래 경로에 한정해 승인**했다. 이번 승인은 운영 마이그레이션·실제 복구·Storage 원본 다운로드·Git commit/push·Cloudflare 변경을 금지한다. 기존 운영 배포 승인을 근거로 이를 이어서 실행하지 않았다.

```text
C:\Users\chlrb\SupabaseBackups\zvyjsibehrbpcmeztkln\20261201-phase1-1-pre\
```

#### 실제 실행과 보안 처리

- MCP 프로젝트 ref/name/ACTIVE_HEALTHY를 재확인했다. direct DB DNS가 이 PC에서 해석되지 않아 사용자 제공 `aws-1-ap-northeast-2.pooler.supabase.com:5432`, database `postgres`, user `postgres.zvyjsibehrbpcmeztkln`의 **session pooler**를 사용했다. DEV에는 접속하지 않았다.
- 공식 Supabase 공개 CA와 Windows 신뢰 CA bundle로 TLS/hostname을 검증했고 native 연결도 `sslmode=verify-full`을 사용했다. 비밀번호는 Production 전용 로컬 숨김 창에서만 받았다. child process의 일시적 `PGPASSWORD` 외에 파일·소스·로그·명령 인자로 저장하지 않았으며 프로세스 종료 후 유지하지 않았다.
- 승인된 외부 폴더의 기존 경로·reparse point를 확인하고 새로 생성했다. 사용자 SID+SYSTEM만 허용하는 NTFS ACL을 적용했으며 **생성된 파일 11개 전부** 재확인해 예상 외 허용 주체 0건이었다. EFS 적용은 이 경로/환경에서 지원되지 않았고 BitLocker 보호 상태는 확인할 수 없었다. 따라서 **저장 시 암호화는 미검증**이며 압축 dump를 암호화된 백업으로 표시하지 않는다.
- Windows native 17.12 `psql`의 config/source catalog 수집, `pg_dumpall --roles-only --no-role-passwords`, `pg_dump --format=custom --quote-all-identifiers`, `pg_restore --list`, `pg_restore --file NUL`, public schema 파일 추출을 실행했다. 연결의 기본 transaction을 READ ONLY로 제한했고 소스 데이터·정책·DDL·cron은 수정하지 않았다.
- 모든 native 명령 7개는 종료 코드 **0**, stderr 진단 byte **0**이었다. 원시 stderr는 로그 파일로 저장하지 않는 실행기를 사용했으며, 이후 예시 명령도 raw 오류를 버리도록 정리했다. 함수·cron·schema 원문은 백업 자료로만 비공개 폴더에 보관하고 채팅/CI 로그에는 출력하지 않았다. 실행기·안전한 상태 정보는 ignored `.cache/phase1-1-tools/`에만 있으며 DB 데이터는 repository 안에 쓰지 않았다.
- 비밀번호 창 취소 전에는 데이터 내보내기를 하지 않았고 사용자 요청으로 재개했다. CA bundle의 순서 변경은 공개 인증서 hash 집합 56개가 동일함을 확인하여 기존 bundle을 유지했다. 첫 포함 범위 검사기는 quoted `TABLE "name"` ACL 표기를 놓쳐 중단했다. 표기를 확인해 대조식을 수정한 뒤 **기존 로컬 archive만** 재검증했으며 DB 보안 guard를 완화하거나 다시 export하지 않았다.

#### 생성 파일과 크기

총 **11개, 781,726 bytes**다. 파일 내용은 이 문서/Git/Cloudflare/DEV/채팅에 복제하지 않는다.

| 파일 | bytes | 용도 |
|---|---:|---|
| `production-pre-phase1-1.dump` | 548,869 | 전체 DB custom archive, Auth 포함 |
| `roles-no-passwords.sql` | 5,594 | DB role·membership 참고 자료, DB role 비밀번호 제외 |
| `platform-config.json` | 26,890 | cron 원문/owner/schedule·Storage 설정/정책·extension·event trigger/role flag |
| `source-catalog.private.json` | 8,461 | 백업 대상 table·policy catalog와 DB 크기 |
| `expected-public-objects.private.json` | 1,921 | 원본 public 제약·index 이름 대조 자료 |
| `public-schema.private.sql` | 32,603 | archive에서 추출한 public DDL, 실행하지 않음 |
| `archive.private.toc` | 59,324 | pg_restore archive 목록, 원문 비공개 |
| `sha256-manifest.json` | 4,530 | 파일 크기/SHA256·검증 종료 코드·범위·한계 |
| `RETENTION-AND-RECOVERY.txt` | 1,417 | 목적·임시 보존/파기 검토·복구 한계 |
| `supabase-root.crt` | 1,367 | 공식 공개 CA 인증서, 비밀 키 아님 |
| `trusted-ca-bundle.crt` | 90,750 | TLS 검증용 신뢰 공개 CA bundle |

주 archive SHA256: `fe2941a34687e5e8a5222b36f68369eb4d8c167502a0abe8abb423cdb59816c1`.

manifest SHA256: `be89738332195dfda2211f1154e6d7fff04584cfa45d97d80b1e2035e6d536ec`. manifest에 나머지 10개 파일의 크기/hash가 있으며 파일들을 다시 읽어 전체 일치를 확인했다. manifest 자신의 hash는 이 문서와 안전한 실행 상태에 따로 기록해 순환 참조를 피했다.

#### 포함 범위·무결성 확인 결과

| 대상 | 실제 확인 |
|---|---|
| Source table catalog / DATA 항목 | public 6/6, auth 27/27, storage 10/10, cron 2/2, vault 1/1. realtime은 table catalog 3개 중 partition parent 1개를 제외한 DATA 대상 2개 모두 포함. 전체 예상 DATA 항목 누락 0건 |
| 업무 객체 | public 6개 table DATA, 두 View, 세 기존 앱 함수, ensure_rls event trigger 항목 포함 |
| 권한·RLS | public 6개 table RLS/ACL 항목, public/Storage 정책 누락 0건, column ACL 12개 항목 확인. 실제 원래의 넓은 권한도 archive에 보존되며 이를 운영에 되살리는 용도로 쓰지 않음 |
| 제약·index | 추출한 public SQL에서 원본 제약 이름 18개와 index 이름 26개 모두 확인. DB에 실제 생성해 검증한 결과는 아님 |
| cron / Storage config | config 파일에 기존 job·bucket·정책 포함. job 또는 삭제 함수를 실행하지 않았고 Storage object byte는 내려받지 않음 |
| Archive 검사 | pg_restore 목록 및 전체 스트림 읽기/해독 종료 코드 0. `--file NUL`에는 DB 접속 인자가 없으며 SQL을 실행한 것이 아님 |
| 실제 행 대조·복구 | 실제 사용자 행/해시/토큰을 출력하지 않음. 원본 snapshot과 복구 DB의 행 수·실제 권한/로그인/무결성 비교는 **미실행**. 실제 복구 성공으로 보고하지 않음 |

이는 논리 백업의 대상 항목·파일 무결성 확인이다. 클러스터 physical backup/PITR/WAL, 외부 Storage 파일, Auth 서비스 설정/API·서명·암호화 root key, extension binary·서버 설정 복구를 보장하지 않는다. 특히 vault DATA 항목이 있다는 사실만으로 encrypted data를 다른 프로젝트에서 복호화할 수 있다고 보지 않는다. 관리 schema/role 충돌과 key/서비스 의존을 검토한 **별도 승인 복구 절차**가 필요하며, raw dump나 role SQL을 운영/DEV에 일괄 실행하지 않는다.

#### 임시 보존 기간과 안전한 파기

- 검증 완료 시각은 **2026-12-01 01:25:53 KST**, 사용자 보존/파기 재검토 기한은 생성 후 7일인 **2026-12-08 01:25:53 KST**로 기록했다. 임시 작업 백업의 보관 상한은 7일을 제안하며 연장에는 목적·기간에 대한 사용자 검토가 필요하다. 자동 삭제 작업은 만들지 않았다.
- 기존 고지는 행사 후 3개월 이내 파기, 실제 자동 삭제는 탈락 신청 rejected_at 30일 초과만 다룬다. 그보다 앞선 유효 보존 기한·삭제 의무가 있으면 우선하며 백업 생성으로 기한을 재시작하거나 legal hold를 임의 부여하지 않는다. 개별 행의 실제 보존 만료 여부는 조회·검증하지 않았다. 미확정 보존 matrix와 Storage lifecycle 문제도 이 백업으로 해결된 것이 아니다.
- 소유자가 삭제 의무/보존 연장 필요를 검토한 뒤 정확한 위 디렉터리와 manifest 파일명을 재확인하고 **해당 파일만 LiteralPath로 삭제**한다. 계산한 부모 경로나 디스크를 재귀 삭제하지 않는다. 삭제·폐기 기록에는 날짜·승인·대상 backup ID만 남기고 개인정보·키·dump 내용은 쓰지 않는다. 실제 파기는 이번에 하지 않았다.
- SSD의 일반 삭제/덮어쓰기는 물리적 영구 삭제를 보장하지 않는다. 높은 보증 수준이 필요하면 검증된 암호화 저장소/키 폐기 또는 별도 승인된 장치 sanitization 절차를 사용한다. `cipher /w`, 전체 디스크 암호화 설정 변경·wipe 등은 수행하지 않았다.

**현재 상태:** 수동 백업 생성·파일 읽기/체크섬·대상 항목 포함 검증 완료. **실제 복구·운영 마이그레이션은 미실행**이며 운영 적용은 이 결과에 대한 사용자 검토 후 별도로 진행한다. Git commit/push·Cloudflare 변경·운영/DEV restore·실제 Storage 파일 다운로드도 하지 않았다.

### Production 운영 반영 재개: 최종 승인 전 점검(2026-12-01 KST)

사용자가 Phase 1-1 운영 반영 재개를 요청했으며 **운영 변경 직전 최종 확인**을 별도 조건으로 지정했다. 아래는 이번에 실제 수행한 읽기/준비 결과다. 아직 운영 migration·commit/push·배포를 실행하지 않았다. 야간 분석의 일반 버그·후기 인증·리팩토링·정규화·디자인 변경·자동 절전은 범위 밖이다.

- MCP에서 PROD `zvyjsibehrbpcmeztkln`과 DEV `byxpuzwamddaemzdquwu`를 각각 확인했고 둘 다 ACTIVE_HEALTHY다. PROD PostgreSQL17.6, DEV17.12를 유지한다. 운영 migration history는 빈 목록이다.
- 운영 preflight를 READ ONLY로 실행해 통과했다. application_open=false, 신청/Storage RESTRICTIVE4개와 전체 관련 정책20개의 정확한 조건·role, 관리자 정책, Storage RLS·owner, 함수/View·cron 전제가 유지된다. 업무110컬럼·제약18개·index26개의 정의 fingerprint는 검증된 DEV와 동일하다. 원본 metadata 조회의 제약16개는 4테이블만 대상으로 하므로 전체6테이블18개와 혼동하지 않는다.
- 최종 SQL SHA256 `11bf7be28f35811f0327207d60db3cd8ebb820d185df150b2c76264b84cf8716`을 유지한다. DEV 이력 `20261130144729`의 검증 SQL과 줄바꿈/양끝 공백 정규화 후 길이22,956·MD5 `af73d8615e2e4a691ce4ec6f4d292925`가 일치한다. 과거 SQL·DEV baseline·guard는 변경하지 않았다.
- 백업11파일·781,726 bytes의 존재/크기, 기존 manifest 자체와 archive의 기록 SHA256, manifest의 전체10항목 체크섬을 다시 확인했다. pg_restore 목록/전체 스트림 읽기 모두 종료0·진단0bytes다. 폴더/파일의 사용자+SYSTEM 외 허용 주체0·reparse point0을 확인했다. 보호 폴더는 제한된 sandbox에서 거부되어 승인 범위의 별도 권한 읽기로 검사했으며, 백업 내용을 출력/분석하거나 복구하지 않았다.
- 백업 기준은 2026-12-01 01:25:53 KST다. 이후 운영 입력·관리 작업·Auth/session·cron의 변경을 정지하거나 개별 행으로 대조하지 않았으므로 **백업 이후 변경이 존재할 수 있다**. 이번 metadata/preflight 성공은 데이터 무변경 또는 백업 최신성의 증명이 아니다. 실제 restore 미시험·저장 암호화 미검증·Storage bytes/외부 key·PITR 미포함 한계가 유지되며 최종 사용자 검토에 포함한다.
- Git main/HEAD `7ddf63a`, remote main도 같은 commit이다. GitHub push 권한=true·repository archived=false·main protected=false와 push dry-run 성공, 기존 Cloudflare Pages check success·canonical 홈페이지200을 확인했다. Pages의 기존 main/public 배포 경로를 유지하며 새 배포 성공/현재 Dashboard 설정 변경을 미리 통과로 표시하지 않는다.
- 배포/commit 후보를 **명시적36파일**로 고정했다: 기존 Phase1-1 추적 변경13개, Phase 보고서1개, 신규 migration1개, development8개, recovery1개, 기존 Phase 검증/tests7개, verification5개다. 실제 목록/각 hash는 ignored `.cache/phase1-1-production/release-manifest.json`에 있다. 공개 배포는 기존 public/뿐이며 DEV ref/URL·server secret 혼입 검사0건이다. DEV 재현 도구·publishable 설정은 public 밖의 개발 자료이고 server secret 값은 포함하지 않는다. 야간 분석19문서·실패 재현 테스트4개는 stage/commit 대상에서 제외해 보존한다. `git add -A`는 사용하지 않는다.
- 신규 회귀나 migration blocker는 확인하지 못했다. 매칭·관리자 저장/출석/시각·모바일·0행 ack·로그아웃 cache는 기존 운영 코드의 독립 문제다. 공유 payload 원인도 HEAD에 존재했다. 새로운 API 인증·정책·DB/브랜드 개편을 Phase1-1의 추가 선행 조건으로 묶지 않는다.
- 적용 전 Advisor는 ERROR2(View), WARN6(anon definer2/authenticated definer3/leaked password1)이다. 실제 적용 후 postflight·effective grant·Advisor가 성공한 뒤 승인된 commit/push와 public 배포로 진행한다. 의도된 definer WARN을 제거하려고 검증된 guard/권한을 바꾸지 않는다.

**다음 gate:** 위 백업 한계·백업 이후 변경 가능성·후기 일시 중단·36파일 범위를 사용자에게 제시하고 최종 진행 확인을 받은 뒤에만 고정 SQL 한 파일을 적용한다. DB 비밀번호가 필요하면 기존 session pooler/verify-full과 로컬 숨김 입력만 사용한다. 실패 시 즉시 중단해 commit 여부를 metadata로 확인하고 임의 재시도·구 개인정보 ACL 복구·자동 containment를 실행하지 않는다.

### Production DB 반영 결과(2026-12-01 07:33 KST, 프런트 배포 준비)

사용자가 백업 한계·백업 이후 변경 가능성과 후기 일시 중단을 수용하고 최종 운영 반영을 승인했다. 실행 직전 `get_project`로 PROD `zvyjsibehrbpcmeztkln`/ACTIVE_HEALTHY를 재확인했다. 로컬 숨김 입력으로만 DB 비밀번호를 받아 기존 session pooler·TLS verify-full로 접속했다. 비밀번호는 자식 프로세스의 일시적인 PGPASSWORD 외에 저장/출력하지 않았다.

- 원본 preflight → `20261130115736_phase1_1_access_privacy.sql` **한 파일** → 원본 postflight 모두 종료0·성공 marker 확인·진단0bytes다. 07:33:36 KST에 COMMIT/검증 완료를 확인했으며 SQL SHA256은 기존 `11bf7be28f35811f0327207d60db3cd8ebb820d185df150b2c76264b84cf8716`이다.
- 두 View의 `security_invoker=true`, anon/authenticated의 cleanup/rls_auto_enable EXECUTE=false, service_role cleanup=true·rls_auto_enable=false, 공개 RPC 결과형 `TABLE(id uuid, participant_number text, gender text)`·웹 EXECUTE=true를 metadata로 확인했다. postflight가 PUBLIC/상속·table/column grant 상한과 관리자 정책·전체20정책을 검증했다.
- `application_open=false`, 신청 차단 RESTRICTIVE4개, 기존 postgres cron active/schedule/command 유지가 확인됐다. 기존 migration history table은 생성하지 않았고 과거 SQL/DEV baseline/sentinel/fixture를 실행하지 않았다.
- Advisor는 07:33:52 KST 관측 결과 ERROR0/WARN4다. 공개 projection RPC의 anon WARN1·authenticated WARN1과 기존 관리자 판별의 authenticated WARN1은 설계상 필요한 definer 경계다. leaked password protection WARN1은 별도 설정/운영 검토 대상으로 남긴다. [함수 EXECUTE 점검](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable), [비밀번호 보호](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection).
- 적용 후 추가 metadata 조회에서 history table의 존재를 가정한 SELECT가 42P01로 실패했다. 읽기 전용 조회였고 migration 실패가 아니다. 존재 여부 조회로 부재를 확인했으며 history를 생성/repair하거나 SQL을 재적용하지 않았다.

운영에서 INSERT/UPDATE·Auth 계정/파일 생성·개인정보 조회를 하지 않았다. 일반 사용자의 관리자 상태 변경 차단은 운영 postflight의 ACL/RLS metadata와 기존 실제 DEV 역할 검증 근거이며 운영 JWT 쓰기 시험은 미실행이다. 다음 단계는 승인된36파일만 선별 commit/push → 기존 Pages public 배포 → 새 HTML/JS·화면/네트워크·cache·내부 자료 비노출 확인이다. 야간 분석19문서·실패 테스트4개는 stage/commit에서 제외한다.

### Production 프런트 배포·최종 확인(2026-12-01)

- release commit: [`7870ef45cac133818f28f586165ce7f403289565`](https://github.com/kyu-choi/youth_campus/commit/7870ef45cac133818f28f586165ce7f403289565). 명시한36파일만 stage/commit/push했다. 최초 staged whitespace 검사에서 SQL 자료4개의 EOF 빈 줄을 발견해 commit/push를 멈추고 그 빈 줄만 정리한 뒤 통과했다. 최종 운영 migration SHA/guard/권한 조건은 바뀌지 않았고 재적용도 하지 않았다. 정리한 파일은 DEV baseline·SQL test baseline·preflight·postflight이며 본문은 동일하다.
- Cloudflare Pages: [release 배포](https://dash.cloudflare.com/?to=/ccb79525802594bd979e5ba34e9cb4b9/pages/view/youth-campus/39ebe9aa-9ab0-44fb-842c-51c71bea6e28) completed/success, 07:37:39 KST. 기존 main/public 경로를 사용했고 Cloudflare 설정·redirect/header/Auth URL은 변경하지 않았다. 운영 주소는 [youth-campus.pages.dev](https://youth-campus.pages.dev/)다.

| 실제 수행한 확인 | 결과 / 한계 |
|---|---|
| 홈페이지·review.html·admin.html·review-admin.html | 모두 HTTP200·정상 bootstrap, 브라우저 pageerror0. 관리자 로그인 화면 로딩만 확인했고 실제 계정 인증/업무 데이터 읽기는 미실행 |
| 소개팅 신청 | application_open=false·4 RESTRICTIVE 정책 metadata 유지. 브라우저 닫힘 안내·입력란0·직접 #application-form 닫힘 확인. 운영 INSERT/업로드 거부 쓰기 시험은 하지 않음 |
| 신규 공개 RPC | 실제 서비스의 get_review_participants에 존재하지 않는 00000000-0000-0000-0000-000000000000만 전달해 [] 확인. 실제 참가자·개인정보는 조회하지 않음 |
| 민감 View 접근 | 익명 HEAD/select=id/limit=0가 HTTP401. 응답 행 본문은 읽지 않음. 실제 일반/관리 JWT 행 접근은 기존 DEV 근거이며 운영 시험 아님 |
| 새 HTML·JS·운영 설정 | index/review HTML·변경 JS3개·supabase-config 총6파일 HTTP200, 줄바꿈 정규화 후 로컬 검증본과 동일. DEV 설정·secret 혼입 없음 |
| 내부 자료 비노출 | AGENTS/README/Phase 문서/migration/.temp/project-ref/.git/config 요청6개 모두 HTTP200이지만 홈페이지와 바이트가 같은 SPA fallback. 내부 원문을 반환하지 않음. 404라고 보고하지 않음 |
| 기존 초록색 로고 | 운영 홈페이지 screenshot과 DOM 확인에서 기존 이미지 로고 없음. 현재 텍스트 타이틀과 기존 공개 디자인 유지 |
| Console/Network | 실행 예외0·예상 밖 HTTP 오류0. 기존 landing_content/landing_links의 404 각1건, 정적 fallback 경고1건·SDK 경고2건 관찰. Console/Network 오류 전체0으로 보고하지 않으며 해당 기존 경로·일반 버그는 수정하지 않음 |
| cache·열린 탭 | HTML/JS 응답 public,max-age=0,must-revalidate와 phase1-1-final URL 확인. 구 View는 거부되므로 오래 열린 구 후기 탭은 강력 새로고침 필요. 사용자의 실제 기존 탭·과거 배포 URL/지역별 CDN cache는 미검증 |

브라우저는 새 익명 context에서 실행했고 Storage·비허용 쓰기 요청은 차단하도록 구성했다. 실제 비허용 요청 발생0, Auth/데이터/파일 쓰기0이다. 실제 관리자 로그인·읽기는 사용자가 평상시 업무 범위에서 직접 확인해야 한다. 운영 행/파일 개수·내용 대조나 실제 후기 제출은 하지 않았으며 데이터 보존은 DML 없는 migration·기존 합성 보존 검증을 근거로 한다.

잔여 위험은 후기 본인/동일 행사/동의 검증과 직접 INSERT·스팸, 신청 payload/파일 metadata 검증, Storage MIME/lifecycle·보존 matrix, 관리자 UUID/MFA/회수와 leaked password protection, 기존 기능 버그·CDN/세션 경계다. Advisor ERROR0이 이 문제들의 해결을 뜻하지 않는다. Phase1-2 시작 전 사용자가 DEC-06의 자격/발급·전달/만료·철회/재발급·회복·재제출과 필요한 DEC-05의 순위/중복/매칭 반영을 결정해야 한다. 일반 회원제는 선택한 모델에 필요한 때만 추가 검토한다. 이번에는 다음 Phase 구현이나 자동 절전을 실행하지 않았다.

이 결과 기록은 별도 문서 commit으로 반영한다. 해당 commit은 public tree를 바꾸지 않으며 같은 정적 산출물의 Pages 성공과 remote main 일치를 마지막으로 확인한다. 야간 분석19문서·실패 재현4테스트는 원문/해시를 보존한 채 별도 후속 작업으로 남긴다.

## 11. 신규 마이그레이션 SQL 전체

## 11. 신규 마이그레이션 SQL 전체

원본은 [`20261130115736_phase1_1_access_privacy.sql`](../supabase/migrations/20261130115736_phase1_1_access_privacy.sql)이다. 아래는 검토용 동일 사본이며 운영 적용 시 원본 한 파일을 사용한다.

```sql
-- Phase 1-1. Review in an isolated PostgreSQL 17 environment before approval.
-- Production has no migration history: DO NOT replay older migrations.
-- No existing rows, columns, constraints, Storage policies or cron jobs change.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '30s';
set local search_path = pg_catalog, public;

do $guard$
declare
  table_name text;
  actual_policies jsonb;
begin
  foreach table_name in array array[
    'application_submissions', 'review_submissions', 'event_participants',
    'dates', 'admin_users', 'site_settings'
  ] loop
    if not exists (
      select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relname = table_name
        and c.relkind = 'r' and c.relrowsecurity
        and pg_get_userbyid(c.relowner) = 'postgres'
    ) then
      raise exception 'Missing table/RLS or unexpected owner: %', table_name;
    end if;
  end loop;
  -- Hold the closed setting against concurrent changes until this transaction
  -- ends. This locks the config row; it does not update any existing data.
  perform 1 from public.site_settings
    where key = 'application_open' and enabled = false for share;
  if not found then
    raise exception 'Applications must remain closed';
  end if;
  if not (select relrowsecurity from pg_class where oid='storage.objects'::regclass) then
    raise exception 'storage.objects RLS must be enabled';
  end if;
  if current_user <> 'postgres' or exists (
    select 1 from pg_roles where rolname in ('anon','authenticated') and (rolsuper or rolbypassrls)
  ) or exists (
    select 1 from pg_auth_members where member in ('anon'::regrole,'authenticated'::regrole)
  ) then
    raise exception 'Unexpected apply role or web role elevation/membership';
  end if;
  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in
      ('is_application_admin','delete_expired_rejected_submissions','rls_auto_enable','get_review_participants')
      and (pg_get_userbyid(p.proowner)<>'postgres' or
        not ((p.proname='get_review_participants' and p.proargtypes='2950'::oidvector)
          or (p.proname<>'get_review_participants' and p.pronargs=0)))
  ) or not exists (
    select 1 from pg_event_trigger where evtname='ensure_rls' and evtenabled='O'
      and evtfoid='public.rls_auto_enable()'::regprocedure and pg_get_userbyid(evtowner)='postgres'
  ) then
    raise exception 'Unexpected function owner/overload or missing RLS event trigger';
  end if;
  if not has_table_privilege('service_role','public.application_submissions','DELETE')
    or not (select rolbypassrls from pg_roles where rolname='service_role') then
    raise exception 'Maintenance role contract changed';
  end if;
  if exists (
    select 1 from (values
      ('event_participant_public',$view$SELECTparticipant.id,participant.date_id,participant.submission_id,participant.participant_number,participant.nickname,submission.name,submission.kakao_id,submission.genderFROMevent_participantsparticipantJOINapplication_submissionssubmissionONsubmission.id=participant.submission_idWHEREsubmission.selection_status='selected'::text;$view$),
      ('review_event_dates',$view$SELECTid,event_date,title,program_type,display_orderFROMdatesWHEREis_active=trueORDERBYdisplay_order,created_at;$view$)
    ) expected(name,definition)
    left join pg_class c on c.oid=to_regclass('public.'||expected.name)
    where c.oid is null or c.relkind<>'v' or pg_get_userbyid(c.relowner)<>'postgres'
      or regexp_replace(pg_get_viewdef(c.oid,true),'[[:space:]]+','','g')<>expected.definition
  ) then
    raise exception 'Unexpected private/public View definition or owner';
  end if;
  -- Exact policy manifest follows: roles, commands, permissiveness, USING and
  -- WITH CHECK are compared, including any unexpected additional policies.
  -- Only whitespace in deparsed expressions is ignored. Public active-date
  -- roles accept the known before/after states, allowing safe reapplication.
  select jsonb_agg(jsonb_build_array(schemaname,tablename,policyname,permissive,
    case when schemaname='public' and tablename='dates'
      and policyname='Allow public active date reads'
      and roles in (array['anon']::name[], array['anon','authenticated']::name[])
      then array['anon','authenticated']::name[] else roles end,
    cmd,regexp_replace(qual,'[[:space:]]+','','g'),
    regexp_replace(with_check,'[[:space:]]+','','g'))
    order by schemaname collate "C",tablename collate "C",policyname collate "C")
    into actual_policies
  from pg_policies where
    (schemaname='public' and tablename in ('application_submissions','review_submissions',
      'event_participants','dates','admin_users','site_settings'))
    or (schemaname='storage' and tablename='objects');
  if actual_policies is distinct from $policies$
[
  ["public","admin_users","Allow admins to read admin users","PERMISSIVE",["authenticated"],"SELECT","is_application_admin()",null],
  ["public","application_submissions","Allow admins to read submissions","PERMISSIVE",["authenticated"],"SELECT","is_application_admin()",null],
  ["public","application_submissions","Allow admins to update submissions","PERMISSIVE",["authenticated"],"UPDATE","is_application_admin()","is_application_admin()"],
  ["public","application_submissions","Allow authenticated application inserts","PERMISSIVE",["authenticated"],"INSERT",null,"true"],
  ["public","application_submissions","Allow public application inserts","PERMISSIVE",["anon"],"INSERT",null,"COALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false)"],
  ["public","application_submissions","Require open applications for anonymous inserts","RESTRICTIVE",["anon"],"INSERT",null,"COALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false)"],
  ["public","application_submissions","Require open applications for authenticated inserts","RESTRICTIVE",["authenticated"],"INSERT",null,"COALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false)"],
  ["public","dates","Allow admins to manage dates","PERMISSIVE",["authenticated"],"ALL","is_application_admin()","is_application_admin()"],
  ["public","dates","Allow public active date reads","PERMISSIVE",["anon","authenticated"],"SELECT","(is_active=true)",null],
  ["public","event_participants","Allow admins to manage event participants","PERMISSIVE",["authenticated"],"ALL","is_application_admin()","is_application_admin()"],
  ["public","review_submissions","Allow admins to read review submissions","PERMISSIVE",["authenticated"],"SELECT","is_application_admin()",null],
  ["public","review_submissions","Allow public review inserts","PERMISSIVE",["anon","authenticated"],"INSERT",null,"true"],
  ["public","site_settings","Allow public application setting reads","PERMISSIVE",["anon","authenticated"],"SELECT","(key='application_open'::text)",null],
  ["storage","objects","Allow admins to read application files","PERMISSIVE",["authenticated"],"SELECT","((bucket_id='application-files'::text)ANDis_application_admin())",null],
  ["storage","objects","Allow admins to update application files","PERMISSIVE",["authenticated"],"UPDATE","((bucket_id='application-files'::text)ANDis_application_admin())","((bucket_id='application-files'::text)ANDis_application_admin())"],
  ["storage","objects","Allow admins to upload application files","PERMISSIVE",["authenticated"],"INSERT",null,"((bucket_id='application-files'::text)ANDis_application_admin())"],
  ["storage","objects","Allow authenticated application file uploads","PERMISSIVE",["authenticated"],"INSERT",null,"(bucket_id='application-files'::text)"],
  ["storage","objects","Allow public application file uploads","PERMISSIVE",["anon"],"INSERT",null,"((bucket_id='application-files'::text)ANDCOALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false))"],
  ["storage","objects","Require open applications for anonymous file uploads","RESTRICTIVE",["anon"],"INSERT",null,"((bucket_id<>'application-files'::text)ORCOALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false))"],
  ["storage","objects","Require open applications for authenticated file uploads","RESTRICTIVE",["authenticated"],"INSERT",null,"((bucket_id<>'application-files'::text)OR(SELECTis_application_admin()ASis_application_admin)ORCOALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false))"]
]
$policies$::jsonb then
    raise exception 'RLS policy definition/role drift: stop and review metadata';
  end if;
  -- Metadata only. Never execute the cleanup function as a migration check.
  if to_regclass('cron.job') is null or (
    select count(*) from cron.job
    where command like '%delete_expired_rejected_submissions%'
  ) <> 1 or not exists (
    select 1 from cron.job where active and username='postgres'
      and schedule='20 3 * * *' and command='select public.delete_expired_rejected_submissions();'
  ) then
    raise exception 'Expected unchanged postgres cleanup schedule';
  end if;
end
$guard$;

-- Preserve this function's OID and every dependent policy. Definer is necessary
-- for the admin_users lookup: its SELECT policy itself calls this function.
create or replace function public.is_application_admin()
returns boolean
language sql stable security definer
set search_path = pg_catalog
as $function$
  select auth.uid() is not null and exists (
    select 1 from public.admin_users
    where email = auth.email() and is_active = true
  );
$function$;
revoke all on function public.is_application_admin() from public, anon;
grant execute on function public.is_application_admin() to authenticated, service_role;

-- Cron runs as postgres. service_role retains its existing base DELETE/RLS
-- bypass privileges. Invoker removes unnecessary privilege escalation entirely.
alter function public.delete_expired_rejected_submissions() security invoker;
alter function public.delete_expired_rejected_submissions() set search_path = pg_catalog;
revoke all on function public.delete_expired_rejected_submissions()
  from public, anon, authenticated;
grant execute on function public.delete_expired_rejected_submissions() to service_role;

-- Keep owner, body and ensure_rls event trigger. This is not a web RPC.
revoke all on function public.rls_auto_enable()
  from public, anon, authenticated, service_role;

-- Keep legacy columns for administrative consumers; base RLS now applies.
alter view public.event_participant_public set (security_invoker = true);
alter view public.review_event_dates set (security_invoker = true);

-- Active dates are public metadata for both signed-out and signed-in visitors.
-- No application_submissions or event_participants RLS is broadened.
alter policy "Allow public active date reads" on public.dates
  to anon, authenticated;

-- Explicit public projection. Definer is the narrow exception needed to avoid
-- granting public access to either private base table. No dynamic SQL, no PII
-- snapshots, no nickname (which may contain a real name), no submission ID.
-- Participant UUID is retained solely for existing review FK compatibility.
create or replace function public.get_review_participants(p_date_id uuid)
returns table (id uuid, participant_number text, gender text)
language sql stable security definer
set search_path = pg_catalog
as $function$
  select participant.id, participant.participant_number,
    case when submission.gender in ('남성', '여성', '기타 / 응답하지 않음')
      then submission.gender else null end as gender
  from public.event_participants participant
  join public.application_submissions submission
    on submission.id = participant.submission_id
    and submission.date_id = participant.date_id
  join public.dates event_date on event_date.id = participant.date_id
  where participant.date_id = p_date_id
    and event_date.is_active = true
    and submission.selection_status = 'selected'
    -- participant_number is free text in existing data: never expose arbitrary
    -- names, phone numbers, handles, whitespace padding or long numeric strings.
    -- Keep the current documented event-number format, without rewriting rows.
    and participant.participant_number ~ '^(남자|여자) [1-9][0-9]{0,2}번$'
  order by participant.participant_number;
$function$;
revoke all on function public.get_review_participants(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_review_participants(uuid)
  to anon, authenticated, service_role;
comment on function public.get_review_participants(uuid) is
  'Intentional public projection: active event participant UUID/number/gender only. Not proof of participant identity; Phase 1-2 must authenticate review submissions.';

-- Table REVOKE alone does not remove old column grants. Clear both layers.
do $grants$
declare
  object_name text;
  column_list text;
begin
  foreach object_name in array array[
    'application_submissions', 'review_submissions', 'event_participants',
    'dates', 'admin_users', 'site_settings',
    'event_participant_public', 'review_event_dates'
  ] loop
    execute format('revoke all privileges on table public.%I from public, anon, authenticated', object_name);
    select string_agg(format('%I', a.attname), ', ' order by a.attnum)
      into column_list
    from pg_attribute a
    where a.attrelid = format('public.%I', object_name)::regclass
      and a.attnum > 0 and not a.attisdropped;
    execute format('revoke all privileges (%s) on table public.%I from public, anon, authenticated',
      column_list, object_name);
  end loop;
end
$grants$;

grant select on public.dates, public.site_settings, public.review_event_dates
  to anon, authenticated;
grant select on public.application_submissions, public.review_submissions,
  public.event_participants, public.admin_users, public.event_participant_public
  to authenticated;
grant insert, update on public.dates, public.event_participants to authenticated;

-- authenticated is shared by regular users and admins: grants are only the SQL
-- ceiling; the unchanged admin USING + WITH CHECK policies authorize each row.
grant update (
  payment_status, selection_status, matching_status, match_group, matched_with,
  admin_note, score, reviewed_at, date_id, preferred_date, rejected_at, selected_at,
  ai_character_photos
) on public.application_submissions to authenticated;

-- Public INSERT excludes IDs/timestamps and all administrative state. Defaults
-- remain unpaid/pending/NULL; the admin UI displays NULL 1:1 status as unmatched.
-- application_open=false and existing restrictive policies still deny INSERT.
grant insert (
  payload, date_id, name, phone, applicant_name, applicant_phone, kakao_id, gender,
  birth_year, region, school, major, residence, job, height, weight, smoking,
  program_type, preferred_date, companion_name, preferred_age, avoided_age,
  avoided_person, ideal_type, self_intro, drink, drink_temperature,
  privacy_confirmed, student_status_confirmed, after_meeting_confirmed,
  refund_confirmed, kakao_required_confirmed, employment_files, profile_photos
) on public.application_submissions to anon, authenticated;

-- Preserve the current anonymous review flow until Phase 1-2. Self-reported
-- name/contact and participant/choice IDs are NOT verified. Private snapshots,
-- submission IDs and created_at/id cannot be supplied through the table API.
grant insert (
  payload, date_id, event_date, reviewer_participant_id, reviewer_name,
  invite_kakao_id, participant_gender, participant_number, overall_satisfaction,
  traffic_source, has_after_interest, first_choice, first_choice_participant_id,
  second_choice, second_choice_participant_id, third_choice,
  third_choice_participant_id, choice_reason, good_points, improvement_points,
  next_participation, operation_consent, contact_share_consent,
  one_way_private_confirmed
) on public.review_submissions to anon, authenticated;

do $verify$
declare
  web_role text;
  object_name text;
  column_name text;
  expected_read boolean;
  expected_write boolean;
  expected_insert boolean;
  expected_update boolean;
  application_insert_columns constant text[] := array[
    'payload','date_id','name','phone','applicant_name','applicant_phone','kakao_id','gender',
    'birth_year','region','school','major','residence','job','height','weight','smoking',
    'program_type','preferred_date','companion_name','preferred_age','avoided_age',
    'avoided_person','ideal_type','self_intro','drink','drink_temperature',
    'privacy_confirmed','student_status_confirmed','after_meeting_confirmed',
    'refund_confirmed','kakao_required_confirmed','employment_files','profile_photos'];
  application_update_columns constant text[] := array[
    'payment_status','selection_status','matching_status','match_group','matched_with',
    'admin_note','score','reviewed_at','date_id','preferred_date','rejected_at','selected_at','ai_character_photos'];
  review_insert_columns constant text[] := array[
    'payload','date_id','event_date','reviewer_participant_id','reviewer_name',
    'invite_kakao_id','participant_gender','participant_number','overall_satisfaction',
    'traffic_source','has_after_interest','first_choice','first_choice_participant_id',
    'second_choice','second_choice_participant_id','third_choice','third_choice_participant_id',
    'choice_reason','good_points','improvement_points','next_participation',
    'operation_consent','contact_share_consent','one_way_private_confirmed'];
begin
  foreach web_role in array array['anon', 'authenticated'] loop
    foreach object_name in array array[
      'application_submissions', 'review_submissions', 'event_participants',
      'dates', 'admin_users', 'site_settings',
      'event_participant_public', 'review_event_dates'
    ] loop
      expected_read := web_role='authenticated'
        or object_name in ('dates','site_settings','review_event_dates');
      expected_write := web_role='authenticated' and object_name in ('dates','event_participants');
      if has_table_privilege(web_role,'public.'||object_name,'SELECT') <> expected_read
        or has_table_privilege(web_role,'public.'||object_name,'INSERT') <> expected_write
        or has_table_privilege(web_role,'public.'||object_name,'UPDATE') <> expected_write then
        raise exception 'Unexpected effective SELECT/INSERT/UPDATE ceiling: % %',web_role,object_name;
      end if;
      for column_name in select a.attname from pg_attribute a
        where a.attrelid=format('public.%I',object_name)::regclass
          and a.attnum>0 and not a.attisdropped
      loop
        expected_insert := expected_write
          or (object_name='application_submissions' and column_name=any(application_insert_columns))
          or (object_name='review_submissions' and column_name=any(review_insert_columns));
        expected_update := expected_write or (web_role='authenticated'
          and object_name='application_submissions' and column_name=any(application_update_columns));
        if has_column_privilege(web_role,'public.'||object_name,column_name,'SELECT') <> expected_read
          or has_column_privilege(web_role,'public.'||object_name,column_name,'INSERT') <> expected_insert
          or has_column_privilege(web_role,'public.'||object_name,column_name,'UPDATE') <> expected_update then
          raise exception 'Unexpected effective column privilege: % %.%',web_role,object_name,column_name;
        end if;
      end loop;
      if has_table_privilege(web_role, 'public.' || object_name, 'TRUNCATE')
        or has_table_privilege(web_role, 'public.' || object_name, 'TRIGGER')
        or has_any_column_privilege(web_role, 'public.' || object_name, 'REFERENCES')
        or has_table_privilege(web_role, 'public.' || object_name, 'DELETE')
        or has_table_privilege(web_role, 'public.' || object_name, 'MAINTAIN') then
        raise exception 'Unexpected inherited/table/column privilege: % %', web_role, object_name;
      end if;
    end loop;
    if has_function_privilege(web_role, 'public.delete_expired_rejected_submissions()', 'EXECUTE')
      or has_function_privilege(web_role, 'public.rls_auto_enable()', 'EXECUTE')
      or has_column_privilege(web_role, 'public.application_submissions', 'payment_status', 'INSERT')
      or has_column_privilege(web_role, 'public.application_submissions', 'selection_status', 'INSERT')
      or has_column_privilege(web_role, 'public.application_submissions', 'matching_status', 'INSERT')
      or has_column_privilege(web_role, 'public.application_submissions', 'admin_note', 'INSERT') then
      raise exception 'Unexpected effective function or administrative INSERT privilege: %', web_role;
    end if;
  end loop;
  if exists (
    select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl
    where p.oid in ('public.is_application_admin()'::regprocedure,
      'public.delete_expired_rejected_submissions()'::regprocedure,
      'public.rls_auto_enable()'::regprocedure,'public.get_review_participants(uuid)'::regprocedure)
      and acl.grantee=0
  ) or has_function_privilege('anon','public.is_application_admin()','EXECUTE')
    or not has_function_privilege('authenticated','public.is_application_admin()','EXECUTE')
    or not has_function_privilege('service_role','public.delete_expired_rejected_submissions()','EXECUTE')
    or has_function_privilege('service_role','public.rls_auto_enable()','EXECUTE')
    or not has_function_privilege('anon','public.get_review_participants(uuid)','EXECUTE')
    or not has_function_privilege('authenticated','public.get_review_participants(uuid)','EXECUTE') then
    raise exception 'PUBLIC or intended effective function privileges differ';
  end if;
  if exists (
    select 1 from pg_class c where c.oid in
      ('public.event_participant_public'::regclass,'public.review_event_dates'::regclass)
      and not coalesce(c.reloptions @> array['security_invoker=true'],false)
  ) or exists (
    select 1 from pg_proc p where p.oid in
      ('public.is_application_admin()'::regprocedure,'public.get_review_participants(uuid)'::regprocedure)
      and (not p.prosecdef or not coalesce(p.proconfig @> array['search_path=pg_catalog'],false)
        or pg_get_userbyid(p.proowner)<>'postgres')
  ) or (select prosecdef from pg_proc where oid='public.delete_expired_rejected_submissions()'::regprocedure)
    or (select pg_get_function_result('public.get_review_participants(uuid)'::regprocedure))
      <> 'TABLE(id uuid, participant_number text, gender text)' then
    raise exception 'Unexpected view/function security mode or public return fields';
  end if;
end
$verify$;

notify pgrst, 'reload schema';
commit;
```
