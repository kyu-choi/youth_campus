# Supabase 개발 안내

이 디렉터리는 청춘캠퍼스의 PostgreSQL/RLS/Storage migration과 향후 Edge Function을 관리합니다. 현재 운영 DB에는 실제 데이터가 있고 로컬 migration history와 운영 migration history가 일치하지 않으므로 기존 SQL을 일괄 재실행하면 안 됩니다.

상세 현재/목표 설계는 [`docs/DATABASE_DESIGN.md`](../docs/DATABASE_DESIGN.md), 보안 문제는 [`docs/SECURITY_AUDIT.md`](../docs/SECURITY_AUDIT.md)를 참조합니다.

## 디렉터리

- `migrations/`: 과거 스키마, policy, data update SQL
- `functions/`: 현재 배포된 repository Edge Function 없음
- `.temp/`: Supabase CLI 생성 metadata. Git 추적 대상이 아님

## 브라우저 연결

- 설정: `public/src/js/config/supabase-config.js`
- client factory: `public/src/js/services/supabase-client.js`
- 신청/후기 data flow: `public/src/js/services/`
- 관리자 page controller: `public/src/js/pages/`

브라우저에는 publishable key만 사용합니다. service-role/secret key를 HTML, JavaScript, 문서, 로그에 저장하지 않습니다.

## 현재 주요 객체

- tables: `application_submissions`, `review_submissions`, `event_participants`, `dates`, `admin_users`, `site_settings`
- views: `event_participant_public`, `review_event_dates`
- bucket: private `application-files`
- functions: `is_application_admin`, `delete_expired_rejected_submissions`, `rls_auto_enable`
- setting: `site_settings.application_open`

## 신청 중단

현재 `application_open=false`이며 다음을 함께 제어합니다.

- 랜딩 신청 버튼과 직접 신청 화면
- application table의 anon/authenticated INSERT
- `application-files`의 일반 사용자 upload

`202611300001_disable_applications.sql`의 RESTRICTIVE 정책을 제거하거나 permissive 정책만 추가해 우회하지 않습니다. 공개 입력 보안 개선과 역할별 검증이 끝나기 전에는 setting을 true로 변경하지 않습니다.

## Migration 원칙

1. 운영 schema/policy/grant/function metadata를 읽기 전용으로 확인합니다.
2. 운영 schema-only baseline과 로컬 예상 schema의 drift를 기록합니다.
3. 실제 개인정보를 development branch에 복사하지 않습니다.
4. 기존 migration을 수정하지 않고 새 forward migration을 생성합니다.
5. Supabase CLI version과 `supabase --help`를 확인합니다. CLI v3는 local-first 동작입니다.
6. 격리 branch/project에서 migration, advisor, anon/authenticated/admin contract를 검증합니다.
7. destructive change나 production 적용은 별도 승인 후 진행합니다.

로컬 SQL에는 column/table/view drop과 운영 데이터 update가 포함되어 있습니다. 파일명이 순서형이라고 해서 새 환경이나 운영 환경에 전부 실행하지 않습니다.

## 보안 원칙

- public/exposed table은 RLS와 최소 GRANT를 함께 검토합니다.
- `TO authenticated`는 authorization이 아니므로 관리자/소유자 조건이 필요합니다.
- SECURITY DEFINER는 고정 search_path, 내부 authorization, PUBLIC EXECUTE 철회를 요구합니다.
- View는 기본적으로 owner 권한으로 base RLS를 우회할 수 있습니다.
- Storage policy는 bucket scope, MIME/size, ownership, lifecycle을 함께 검증합니다.
- 이름, 전화, 카카오 ID, 사진, 신청/후기 payload를 조회하거나 migration 로그에 남기지 않습니다.

## 현재 알려진 drift와 보안 과제

- 운영 migration history는 비어 있지만 로컬에는 16개 SQL이 있습니다.
- 로컬의 `religion` 컬럼과 matching status CHECK는 운영 metadata에서 확인되지 않습니다.
- 운영에는 로컬 이력만으로 설명되지 않는 넓은 GRANT와 `rls_auto_enable` event trigger가 있습니다.
- 공개 참가자 View와 후기 INSERT 정책은 Phase 1 개선 대상입니다.
- 탈락 신청 삭제 함수의 공개 실행 권한과 DB/Storage 보존 불일치를 해결해야 합니다.

## Phase 1-1 검증·운영 적용 자료

- [전체 결과·권한 비교·적용/복구 순서·SQL 전체](../docs/PHASE1_1_ACCESS_PRIVACY.md)
- [새 forward migration](migrations/20261130115736_phase1_1_access_privacy.sql)
- [읽기 전용 metadata 비교](verification/phase1-1-metadata.sql)
- [문제 발생 시 containment SQL](recovery/phase1-1-containment.sql)
- `tests/`: 운영 행을 복사하지 않은 synthetic baseline/fixtures, 역할별 SQL contract, Node 기본 모듈 service test, 선택적 기존 Playwright/Chrome mock smoke test

기존 16개 SQL은 변경하지 않았습니다. 최종 새 migration 한 파일은 DEV 검증 후 2026-12-01 사용자 승인으로 Production DB에도 적용했고 postflight·Advisor ERROR 0을 확인했습니다. 과거 SQL 또는 test fixture를 운영에 실행하지 않습니다. 프런트 배포 상태·실행 명령과 검증 한계는 결과 보고서에 있습니다.

## 독립 개발 프로젝트

- PROD: `zvyjsibehrbpcmeztkln` — 기본 catalog 읽기 전용, 명시적 사용자 승인 범위에서만 운영 변경
- DEV: `byxpuzwamddaemzdquwu` (`youth-campus-dev`) — 사용자 승인 후 합성 테스트 쓰기
- [`development/dev-baseline.sql`](development/dev-baseline.sql): 운영 metadata 기반 신규 bootstrap. 실제 Auth/Storage stub 없음. 승인 전 실행 금지
- [`development/assert-dev.sql`](development/assert-dev.sql), [`development/apply-phase1.sql`](development/apply-phase1.sql): DEV sentinel과 기존 preflight/migration/postflight 적용 순서
- [`development/environment.json`](development/environment.json): 비밀이 아닌 DEV ref/URL/publishable key 및 migration hash
- [`development/dev-tools.py`](development/dev-tools.py): 개발 public 복사/localhost 서버/실제 Auth·Storage 통합 테스트

```powershell
python supabase/tests/dev-safety-test.py
python supabase/development/dev-tools.py --project-id byxpuzwamddaemzdquwu prepare-public
python supabase/development/dev-tools.py --project-id byxpuzwamddaemzdquwu serve
```

아래 명령은 DEV baseline/Phase 적용 및 계정·fixture·파일 생성에 대한 **사용자 승인 후에만** 실행합니다. 플래그 자체가 승인은 아닙니다. DEV secret은 로컬 `YOUTH_CAMPUS_DEV_SECRET_KEY` 환경 변수 또는 터미널 숨김 입력을 사용하며 채팅에 입력하지 않습니다. DB 비밀번호는 이 HTTP 테스트에 필요하지 않습니다.

```powershell
python supabase/development/dev-tools.py --project-id byxpuzwamddaemzdquwu integration --allow-dev-writes --cleanup-transient
# 로컬 Playwright/Chrome/실제 SDK 캐시 준비 후 브라우저까지 포함
python supabase/development/dev-tools.py --project-id byxpuzwamddaemzdquwu integration --allow-dev-writes --browser --cleanup-transient
```

테스트는 합성 관리자/일반 Auth 계정 각 1개, 행사 2개, 신청 2개, 참가자 2개, 후기 1개(브라우저 포함 시 2개), 1x1 PNG 1개를 만듭니다. `--cleanup-transient`는 해당 실행의 Auth 계정·관리자 allowlist·파일을 정리하며, 실행 ID로 구분한 합성 DB fixture는 향후 개발용으로 유지합니다. secret/password/token/signed URL은 출력·저장하지 않습니다. 결과는 ignored `.cache/youth-campus-dev/results/`에 저장합니다. DEV baseline/Phase 적용 및 실제 API 검증 결과·브라우저 실행 환경은 [Phase 보고서](../docs/PHASE1_1_ACCESS_PRIVACY.md)를 참조합니다.

baseline은 빈 DEV에서만 실행합니다. 이후 기획·schema 변경은 DEV에서 새 forward migration으로 검증하며 기존 데이터가 있는 DEV를 자동 reset하거나 baseline을 재실행하지 않습니다. 다른 DEV ref를 사용할 때는 manifest만 바꾸지 말고 도구의 고정 allowlist와 SQL sentinel까지 별도 검토·승인으로 갱신합니다.

## 운영 수동 백업 준비

Production은 Free/자동 백업 없음으로 사용자 확인됐습니다. Windows native PostgreSQL 17.12 client를 ignored `.cache/phase1-1-tools/pg17-client/pgsql/bin/`에 준비했습니다. 실제 export는 경로·민감 DB/Auth 데이터 포함 범위의 별도 승인 전 실행하지 않습니다. [기존 Phase 보고서](../docs/PHASE1_1_ACCESS_PRIVACY.md)의 수동 백업·검사·복구 절차를 따릅니다. [`verification/phase1-1-backup-config.sql`](verification/phase1-1-backup-config.sql)은 승인 후 외부 비공개 파일에만 출력할 config 보조 자료이며 데이터 백업 자체가 아닙니다. Storage 원본 파일은 DB dump에 포함되지 않으며 실제 백업 생성·복구 검증 전에는 운영 migration을 적용하지 않습니다.

2026-12-01 사용자 승인으로 외부 비공개 경로에 실제 DB/Auth/role/config 백업을 생성하고 archive 목록/전체 읽기·SHA256·대상 항목 검사를 완료했습니다. 실제 복구·운영 migration은 미실행입니다. 파일 목록·hash·암호화/서비스 복구 한계·7일 보존 재검토 시각은 위 보고서의 “승인된 Production 수동 백업 결과”를 따릅니다. 백업 파일이나 내용을 repository/DEV/Cloudflare/채팅에 복제하지 않습니다.
