# 청춘캠퍼스 보안 감사 보고서

> Phase 1-1 상태(2026-12-01): 최종 운영 migration을 적용하고 postflight를 통과했다. Security Advisor ERROR는 2→0, WARN은 6→4다. 전체 결과·권한 비교·SQL·복구는 [PHASE1_1_ACCESS_PRIVACY.md](PHASE1_1_ACCESS_PRIVACY.md)에 있다. 아래 S-01~S-13의 최초 발견 사항은 적용 전 기준이며 후기 본인 인증 등 잔여 위험은 계속 남는다.

## 1. 감사 범위와 현재 보호 상태

기준은 커밋 `adb0691`과 2026-11-30 운영 Supabase 읽기 전용 메타데이터다. 실제 개인정보 행과 Storage 객체 내용은 조회하지 않았다. Cloudflare/GitHub/Supabase 계정 구성원은 도구 권한이 없어 확인하지 못했다.

현재 소개팅 신청 중단은 다음 세 층에서 확인된다.

1. 랜딩 버튼과 직접 해시 화면이 `application_open=false`를 표시한다.
2. 신청 서비스가 제출 직전 상태를 재조회하고 fail-closed로 거부한다.
3. 운영 DB에 anon/authenticated INSERT RESTRICTIVE 정책, Storage에 해당 bucket용 RESTRICTIVE 정책이 존재한다.

따라서 현재 일반 Data API 경로의 신규 신청과 `application-files` 업로드는 차단된다. 관리자 Storage 업로드는 의도대로 예외다. 이 결론은 정책 메타데이터에 대한 것으로, 실제 쓰기 요청은 데이터 변경 제한 때문에 수행하지 않았다.

## 2. 주요 발견 사항

### S-01. 공개 참가자 View가 이름과 카카오 ID를 노출 — Critical

- 위치: 운영 `public.event_participant_public`, 로컬 `202605120001_dates_event_participants_selection.sql:103-116`, `review-form-service.js:95-116`
- **확인**: View는 selected 신청자의 `submission_id`, 참가자 번호/닉네임, `name`, `kakao_id`, `gender`를 반환한다. anon/authenticated에 SELECT가 있고 View owner는 `postgres`, `security_invoker` 옵션이 없다.
- 문제: 익명 사용자가 날짜 UUID를 알거나 활성 날짜/후기 UI를 순회해 참가자 실명과 연락 식별자를 열람할 수 있다. 기본 SECURITY DEFINER View 동작은 base table RLS를 우회한다.
- 권장: 즉시 anon SELECT를 철회하고, 후기 UI용 View/RPC에는 `participant id`, `date_id`, 표시용 번호, 최소 성별만 반환한다. PostgreSQL 15+에서는 `security_invoker=true`를 사용하되 필요한 공개 행 정책을 명시하거나, 검증된 SECURITY DEFINER RPC가 최소 필드만 반환하게 한다.
- 영향/호환성: 후기 UI가 현재 `name/kakao_id/submission_id`로 enrichment하므로 서비스 변경이 함께 필요하다. 기존 행은 변경하지 않는다.
- 위험: View만 줄이면 현재 후기 관리자 화면에 필요한 denormalized 값 생성이 달라질 수 있다.
- 검증: anon으로 View schema/결과 필드 확인, 다른 날짜 접근 거부, 정상 참가자의 후기 제출, 관리자 후기 조회를 preview에서 검증한다.

### S-02. 공개 후기 INSERT가 모든 행을 허용하고 참가자 신원을 검증하지 않음 — Critical

- 위치: 운영 `review_submissions` 정책 `Allow public review inserts`, `review-form-service.js:4-65`
- **확인**: anon/authenticated 정책은 `WITH CHECK (true)`다. 테이블 권한도 INSERT에 한정되지 않고 넓다. 브라우저가 reviewer/choice ID, 이름, 카카오 ID, 동의 boolean, payload를 직접 전송한다.
- 문제: 공격자가 UI를 거치지 않고 참가자를 사칭하거나 임의 선택/연락처/동의 상태를 기록해 매칭 결과와 개인정보를 오염시킬 수 있다. 중복 제출 제한과 rate limit도 없다.
- 권장: 공개 table INSERT를 철회하고 단일 RPC 또는 Edge Function으로 받는다. 입력 allowlist, 활성 행사, participant id/번호 일치, 선택 상대 성별/행사, 중복 선택, 필수 동의, 중복 제출 정책을 서버에서 검증한다. 연락처는 서버가 base table에서 결합하고 공개 입력을 신뢰하지 않는다.
- 영향/호환성: 기존 후기 행은 보존한다. 새 경로 도입 후 프런트 호출만 교체한다.
- 위험: 행사 현장의 익명 제출 UX를 깨뜨릴 수 있으므로 일회용 참가자 토큰 또는 행사 코드 설계가 필요하다.
- 검증: 변조된 reviewer/choice/date/payload, 중복·과다 요청, 정상/비정상 참가자 matrix를 테스트한다.

### S-03. 개인정보 삭제 함수가 익명 실행 가능 — Critical

- 위치: 운영 `delete_expired_rejected_submissions()` ACL, 로컬 migration 146-156
- **확인**: SECURITY DEFINER 함수이며 `PUBLIC`, `anon`, `authenticated`, `service_role`에 EXECUTE가 있다. rejected_at 30일 초과 신청 행을 DELETE한다.
- 문제: 누구나 반복 실행해 예정된 보존 작업을 임의 시점에 촉발할 수 있다. FK `event_participants.submission_id ON DELETE CASCADE` 때문에 연관 참가자, 선택 참조가 연쇄 변경될 수 있다. 삭제 시 Storage 객체는 함께 지워지지 않는다.
- 권장: PUBLIC/anon/authenticated EXECUTE를 철회하고 service_role 또는 전용 maintenance role만 허용한다. cron owner와 실행 권한을 확인한다. 삭제 전에 Storage lifecycle과 감사 로그를 포함한 서버 작업으로 재설계한다.
- 영향/호환성: 함수 본문과 cron schedule을 유지할 수 있어 데이터 구조 영향은 없다.
- 검증: anon/authenticated RPC가 permission denied, cron role만 성공, dry-run count 및 FK/Storage 정합성 검증. 실제 삭제는 별도 승인과 백업 후 진행한다.

### S-04. Application 공개 INSERT가 재개 시 관리자 컬럼까지 허용 — High

- 위치: `application_submissions` grants/policies, `application-form-service.js:28-69`
- **확인**: 현재 `application_open=false` RESTRICTIVE 정책 때문에 INSERT는 막혀 있다. 그러나 재개 시 anon은 table-level INSERT 권한을 갖고 정책은 설정값만 검사한다. `selection_status`, `payment_status`, `matching_status`, `score`, `admin_note`, `matched_with`, 파일 metadata 등 서버 관리 컬럼에 column allowlist가 없다.
- 문제: 신청 재개 시 직접 REST 요청으로 선정/결제/매칭 상태를 위조할 수 있다. UI의 고정값은 보안 경계가 아니다.
- 권장: 재개 전 anon table INSERT를 철회하고 allowlisted 인자만 받는 RPC/Edge Function을 도입한다. 차선으로 anon INSERT column grant를 공개 필드에만 부여하고 서버 관리 컬럼에는 default/CHECK/trigger를 적용한다.
- 영향/호환성: 기존 데이터와 관리자 UPDATE는 보존한다.
- 위험: RPC schema cache와 파일 업로드 순서를 함께 조정해야 한다.
- 검증: 공개 컬럼 정상 제출, 관리자 전용 컬럼 포함 요청 거부, application_open false/true 양 상태 테스트.

### S-05. 테이블 권한이 RLS 필요 범위보다 지나치게 넓음 — High

- 위치: 운영 information_schema grants
- **확인**: anon/authenticated에 여러 public table의 DELETE/INSERT/REFERENCES/SELECT/TRIGGER/TRUNCATE/UPDATE가 부여되어 있다. 예: `admin_users`, `dates`, `event_participants`, `review_submissions`; authenticated는 `application_submissions`에도 광범위 권한을 가진다. View에도 ALL에 가까운 권한이 표시된다.
- 문제: RLS가 행 DML을 일부 막지만 least privilege가 아니며, 정책 오류 시 피해 범위가 커진다. TRUNCATE는 RLS의 행 정책 대상이 아니다. 일반 웹 토큰만으로 PostgREST가 TRUNCATE를 직접 노출하지는 않지만 불필요한 권한 자체를 제거해야 한다.
- 권장: 객체별 실제 API 동작표를 만든 뒤 `REVOKE ALL` 후 SELECT/INSERT/UPDATE column 단위로 재부여한다. Storage 시스템 schema의 기본 grant는 Supabase 지원 범위를 확인하고 임의 변경하지 않는다.
- 영향/호환성: 관리자 페이지 쿼리별 필요한 권한을 빠뜨리면 장애가 난다.
- 검증: anon/authenticated/admin/service role contract test를 모든 table/view/RPC별로 수행한다.

### S-06. `rls_auto_enable()`가 공개 실행 가능 — High

- 위치: 운영 함수 ACL 및 event trigger `ensure_rls`
- **확인**: 함수는 SECURITY DEFINER event-trigger function이고 PUBLIC/anon/authenticated EXECUTE가 있다. 활성 event trigger가 public table 생성 시 RLS를 켠다.
- 문제: event-trigger function은 일반 RPC 용도가 아니며 공개 권한이 필요 없다. SECURITY DEFINER 함수는 future platform/extension 변화에 따라 공격 표면이 된다.
- 권장: PUBLIC/anon/authenticated EXECUTE를 철회하고 event trigger 소유/호출 경로만 유지한다. Supabase 관리 기능인지 확인 후 함수/trigger를 임의 삭제하지 않는다.
- 검증: 새 test table 생성은 production이 아닌 branch에서 수행하고 자동 RLS 활성화가 유지되는지 확인한다.

### S-07. View 두 개가 SECURITY DEFINER 기본 동작 — High

- 위치: `event_participant_public`, `review_event_dates`
- **확인**: owner `postgres`, reloptions 없음. Supabase advisor도 두 View를 ERROR로 보고한다. 참고: [Supabase `security_definer_view` lint](https://supabase.com/docs/guides/database/database-linter?lint=0010_security_definer_view)
- 문제: `review_event_dates`는 현재 필드가 비민감하지만 base table RLS를 우회한다. `event_participant_public`는 S-01의 직접 노출로 이어진다.
- 권장: 공개 계약이 정말 필요한지 먼저 줄이고, 가능한 경우 `security_invoker=true`와 명시적 base RLS를 사용한다. 단순히 옵션만 바꾸면 anon이 base table 권한/RLS 때문에 깨질 수 있으므로 함께 테스트한다.

### S-08. Storage MIME 제한과 서버 검증 부재 — High

- 위치: `application-files` bucket, 신청 form/service
- **확인**: bucket은 private, 10 MiB 제한이 있으나 `allowed_mime_types=NULL`이다. 파일 input에 `accept`가 없고 업로드 전에 크기/확장자/MIME/magic-byte 검증이 없다.
- 문제: 신청 재개 시 임의 콘텐츠 업로드, 비용 증가, 관리자 다운로드 시 악성 파일 노출 위험이 있다. 브라우저 `file.type`은 신뢰할 수 없다.
- 권장: 필요한 image/PDF MIME allowlist, 더 작은 유형별 크기, 서버 magic-byte 검사, 다운로드 시 안전한 Content-Disposition, malware scan/격리를 설계한다.
- 영향/호환성: 기존 객체의 MIME 분포를 개인정보 내용 없이 집계한 뒤 제한해야 정상 파일을 차단하지 않는다.

### S-09. 보존 고지와 실제 삭제 범위가 일치하지 않음 — High

- 위치: `application-config.js:10-11`, 삭제 함수/cron, Storage
- **확인**: UI는 행사 후 3개월 이내 폐기를 고지한다. DB 함수는 `rejected_at` 기준 30일이 지난 rejected 신청만 삭제한다. pending/selected 신청, 후기, 참가자, Storage 파일의 행사 후 3개월 삭제 로직은 확인되지 않았다.
- 문제: 고지보다 오래 보존될 가능성과 DB 행만 삭제되고 파일은 남는 불일치가 있다.
- 권장: 법적 근거와 운영 필요를 확정해 데이터 분류별 retention matrix를 만들고, DB+Storage를 동일 job id로 삭제/익명화하며 감사 로그를 남긴다. 자동 삭제 전에 backup/hold/실패 재처리를 설계한다.
- 검증: 합성 데이터로 lifecycle integration test, orphan object report, 실제 데이터는 count/hash 수준으로만 검증한다.

### S-10. 공개 저장소/배포 산출물에 내부 메타데이터가 섞일 가능성 — Medium

- 위치: 빈 `.gitignore`, 추적된 `supabase/.temp/*`, 루트 업무 Markdown
- **확인**: `.temp`의 project ref, pooler endpoint, 버전 파일과 내부 업무 문서가 Git에 추적된다. 검사한 `.temp`에는 password 문자열이나 URI credential 형식은 없었다. publishable Supabase key는 공개 클라이언트용이며 secret key가 아니다.
- **추정**: Cloudflare output directory가 저장소 루트면 해당 파일이 정적 URL로 배포될 수 있다. 실제 Pages 설정은 확인하지 못했다.
- 권장: 배포 allowlist/public directory를 사용하고 `.temp`, docs/internal notes를 ignore/untrack한다. 저장소 전체 secret scan과 Pages URL 직접 요청을 Phase 1에서 수행한다. 과거 Git 이력은 강제 재작성하지 않는다.

### S-11. CSP/의존성 고정/보안 헤더 부재 — Medium

- 위치: HTML CDN script, 저장소 root
- **확인**: `@supabase/supabase-js@2` floating CDN을 사용하고 CSP/SRI용 파일이나 Cloudflare `_headers`가 없다. `review.html`에는 inline script가 있다.
- 권장: 정확한 library version 고정, 가능하면 self-host 또는 SRI, nonce/hash 친화적 bootstrap으로 변경한다. CSP(`default-src`, `script-src`, `connect-src`, `img-src`, `frame-ancestors`), Referrer-Policy, X-Content-Type-Options를 preview에서 점진 적용한다.

### S-12. Auth/관리자 식별의 수명주기 취약성 — Medium

- 위치: `admin_users`, `is_application_admin()`
- **확인**: 관리자는 PK인 email과 `auth.email()` 일치로 판별한다. 함수는 SECURITY DEFINER, 고정 search_path, STABLE이며 anon/PUBLIC 실행권한은 없어 기본 구성은 양호하다. Supabase advisor는 leaked-password protection 비활성도 경고한다.
- 문제: 이메일 변경/재사용/오타에 취약하고 Auth user 삭제와 admin row가 자동 연동되지 않는다.
- 권장: `admin_users.user_id uuid REFERENCES auth.users(id)`를 expand/backfill한 뒤 UUID를 기준으로 판별하고 email은 표시/감사용으로 남긴다. 관리자 MFA와 [leaked-password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection)을 검토한다.

### S-13. 탈퇴 팀원 외부 접근 권한은 미검증 — High (운영 확인 필요)

- 확인 불가 범위: GitHub organization/repository collaborators·deploy keys·PAT, Cloudflare members/API tokens/Pages deploy hooks, Supabase organization/project members/API keys/Auth 관리자 계정, Kakao/Instagram 계정, 공유 비밀번호.
- 권장: 소유자가 즉시 계정별 access review를 수행하고 탈퇴 팀원 세션·토큰·deploy key를 철회한다. shared secret은 rotate하고 감사 로그의 마지막 접근을 보존한다. 개인 데이터나 secret을 이 보고서에 기록하지 않는다.

## 3. RLS와 신청 중단 정책 판정

현재 운영 정책 조합은 다음과 같다.

```text
application_submissions INSERT
  anon: permissive(open) AND restrictive(open)
  authenticated: permissive(true) AND restrictive(open)

storage.objects INSERT for application-files
  anon: permissive(bucket AND open) AND restrictive(other bucket OR open)
  authenticated:
    permissive(bucket) 또는 permissive(bucket AND admin)
    AND restrictive(other bucket OR admin OR open)
```

- PostgreSQL에서 permissive 정책끼리는 OR, restrictive 정책은 최종적으로 AND되므로 `open=false`일 때 일반 anon/authenticated 신청 INSERT는 거부된다.
- authenticated 관리자는 신청 table INSERT 예외가 없다. Storage만 관리자 예외가 있다. 현재 관리자 기능은 신청 생성이 아니라 조회/수정/참가자 upsert이므로 기존 기능을 막지 않는다.
- Storage restrictive 식의 `bucket_id <> 'application-files'`는 다른 bucket의 기존 permissive 정책을 방해하지 않기 위한 범위 제한이다. 이 정책 자체가 다른 bucket을 허용하는 것은 아니며 별도 permissive 정책이 있어야 한다.
- `site_settings`는 anon/authenticated에 SELECT만 있고 정책도 `application_open` 키만 허용한다. 일반 사용자가 값을 UPDATE하는 경로는 확인되지 않았다.
- service_role, DB owner, signed upload token 발급 서버는 RLS 우회 가능하다. 저장소에서 그런 공개 서버 경로는 찾지 못했지만 외부 시스템 존재 여부는 미검증이다.

## 4. XSS, Auth, API, 개인정보 점검 요약

| 영역 | 판정 |
|---|---|
| DOM XSS | 공개 renderer는 textContent 중심, 관리자 innerHTML 값은 escape됨. 즉시 exploitable sink는 확인하지 못했다. DB 기반 quick link URL scheme 검증은 필요하다. |
| Auth | 관리자 UI는 로그인 후 RPC와 RLS를 함께 사용한다. 이메일 기반 식별과 MFA/비밀번호 보호 설정은 개선 필요. |
| API | 브라우저가 public table에 직접 INSERT한다. 공개 column allowlist·서버 검증·rate limit이 부족하다. |
| Storage | private bucket과 관리자 signed URL은 양호하나 MIME, lifecycle, orphan cleanup이 없다. |
| 개인정보 | 공개 참가자 View와 후기 enrichment가 가장 큰 노출점이다. retention 구현이 고지와 불일치한다. |
| 신청 중단 | 현재 RESTRICTIVE 정책이 우회 permissive 정책을 제어한다. 관리자/후기/기존 조회는 별도 정책이라 유지된다. |

## 5. Phase 1 보안 검증 체크리스트

1. 변경 전 schema/policy/grant/function ACL을 schema-only로 백업하고 migration drift 기준선을 만든다.
2. S-03/S-06 함수 EXECUTE와 S-05 table grants를 최소화하는 migration을 branch에서 검증한다.
3. S-01 View 노출을 먼저 차단하고 후기용 최소 식별 계약을 정한다.
4. S-02 후기 제출 RPC/Edge Function과 참가자 인증 방법을 도입한다.
5. S-04 신청 재개 전 공개 INSERT allowlist/RPC를 완성한다. `application_open=false`와 RESTRICTIVE 정책은 그때까지 유지한다.
6. Storage MIME/lifecycle/orphan cleanup을 합성 파일로 검증한다.
7. GitHub/Cloudflare/Supabase 탈퇴 팀원 권한과 모든 deploy/API credential을 소유자가 검토·철회한다.
8. Pages 실제 배포 경로에서 `.temp`, SQL, Markdown, source map, 내부 문서 접근 여부를 확인한다.
9. 보안 수정 후 Supabase security/performance advisors와 역할별 contract test를 다시 실행한다.

이번 문서는 취약성 분석만 수행했으며 원격 정책, 권한, Auth, Storage, 데이터는 변경하지 않았다.

## 7. Production Phase 1-1 적용 후 확인(2026-12-01)

사용자 최종 승인으로 원본 migration 한 파일을 적용하고 postflight를 통과했다. Advisor는 View ERROR2→0, WARN6→4(공개 RPC anon1/authenticated1·관리자 판별 authenticated1·leaked password protection1)다. invoker·함수 effective EXECUTE·column allowlist·관리자 RLS·false/4정책을 metadata로 확인했다. 실제 개인정보 조회·운영 JWT 쓰기 시험은 하지 않았다.

후기 본인 인증·payload/파일 검증·Storage lifecycle·관리자 UUID/MFA와 계정 회수 등은 남아 있다. 프런트 배포와 검증 결과는 [Phase 보고서](PHASE1_1_ACCESS_PRIVACY.md)를 따른다.

## 6. Phase 1-1 로컬 개선 및 잔여 위험

| 발견 | 로컬 개선 / 운영 적용 후 기대 | 현재 운영 상태 |
|---|---|---|
| S-01, S-07 | 두 View invoker, 민감 View anon 철회, 공개 최소 projection RPC와 후기 코드 전환 | DB 적용·postflight 통과, 프런트 배포는 최신 Phase 기록 참조 |
| S-03 | cleanup invoker + PUBLIC/웹 EXECUTE 철회; postgres cron과 service_role만 유지 | 운영 적용·권한 확인 완료 |
| S-04 | 신청 INSERT column allowlist와 프런트 상태값 제거. false와 restrictive 정책 유지 | DB 적용; 재개 금지 |
| S-05 | table/column ACL 동시 정리; 불필요한 DELETE/TRUNCATE/TRIGGER/REFERENCES/MAINTAIN 철회 | 운영 적용·postflight 통과 |
| S-06 | event trigger 웹/service_role EXECUTE 철회, owner와 event trigger 유지 | 운영 적용·권한 확인 완료 |
| S-12 일부 | admin 검사에 uid 존재 확인, pg_catalog search_path, 기존 RLS 의존 유지 | 운영 적용; UUID/MFA 전환 제외 |
| S-02 | 공개 개인 snapshot 입력 권한 축소 및 브라우저 payload 로그 제거 | 본인 인증/선택 위조 위험은 계속 Critical, Phase 1-2 |

공개 RPC의 참가번호/성별/참가자 UUID는 활성 날짜를 알면 누구나 열람 가능한 의도된 최소 계약이다. 다른 **활성** 행사도 조회할 수 있으며 접근 토큰이나 본인 확인으로 오해하면 안 된다. 기존 개인정보 View와 base table은 일반 사용자에게 차단된다. 공개 경로를 완전히 비공개로 전환하는 작업은 Phase 1-2 인증 설계와 함께 수행한다.

`get_review_participants`는 공개 SELECT projection을 위해 제한적으로 definer를 유지한다. advisor의 [익명 definer 실행 경고](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable)는 새 공개 함수에 남을 수 있다. [인증 사용자 definer 실행 경고](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable)도 관리자 판별 함수와 이 RPC에 남을 수 있으므로 자동으로 모든 경고가 사라졌다고 판정하지 않는다. 운영 적용 후 실제 advisor 확인이 필요하다.

추가 확인: public default ACL이 postgres/supabase_admin이 만드는 미래 객체에도 넓은 웹 권한을 부여한다. 플랫폼 공통 default 변경은 이번 범위에서 제외했으며 새 객체마다 명시적 REVOKE가 필요하다. 운영 cron은 실제 활성/postgres owner로 확인했지만 최근 성공 로그·삭제 결과·Storage 정합성은 조회하지 않았다. 원격 로그에는 개인정보가 포함될 수 있어 이번에는 조회하지 않았다.

최종 검증에서 공개 RPC에 행사 관계 일치 조건이 없고 참가번호가 자유 text라는 추가 위험을 확인했다. 최종 SQL에 신청/참가자 date_id 일치와 `남자 N번`/`여자 N번`(1~999) 형식 제한을 추가했다. 형식 밖 개인정보는 공개하지 않으며 기존 데이터는 변경하지 않는다. 운영 호환성은 사용자 실행 집계 8개 카운트 0을 근거로 현재 전처리가 불필요하다고 판단한다. 현재 활성 selected 대상이 없으므로 미래 번호·행사 관계 호환성을 보증하지 않는다. 행 번호와 UUID의 외부 연결 가능성, 후기 사칭 위험은 남아 있다. guard는 실제 정책 정의/역할, Storage RLS와 owner 등을 검사하고 postflight는 전체 column ACL/PUBLIC EXECUTE를 확인한다.

사용자 승인으로 독립 DEV에 baseline과 최종 Phase 1-1을 적용하고 실제 Auth 로그인/refresh, 사용자 JWT PostgREST/Storage/signed URL, Chrome 관리자 상태 저장/participant UPSERT/후기 상호 매칭을 통과했다. DEV Security Advisor는 ERROR 0, 의도된 definer WARN 2종(총 3건), private sentinel의 RLS deny-all INFO 1건이다. 익명/일반 사용자 cleanup EXECUTE=false는 effective privilege로 확인했고 삭제 함수를 수동 호출하지 않았다. 실패한 테스트 도구의 필수 선택/기본 필터 처리를 보완했으며 제품·정책·guard는 완화하지 않았다. 테스트 계정/파일은 정리하고 성공 실행의 합성 DB fixture만 유지했다. 운영은 미적용이며 별도 승인·최신 preflight·백업/배포 확인 후 진행할 수 있다. 상세 결과·잔여 위험·명령은 기존 [Phase 1-1 보고서](PHASE1_1_ACCESS_PRIVACY.md)의 최신 DEV 절을 따른다.
