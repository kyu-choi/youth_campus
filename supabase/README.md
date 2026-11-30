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

이번 repository 구조화 작업은 SQL, 운영 schema, policy, Auth, Storage를 변경하지 않습니다.
