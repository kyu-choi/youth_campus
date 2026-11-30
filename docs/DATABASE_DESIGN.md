# 청춘캠퍼스 데이터베이스 통합 설계 명세

> Phase 1-1 상태(2026-12-01): Production에 최종 migration 한 파일을 적용하고 postflight·Security Advisor ERROR 0을 확인했다. 아래 최초 조사 스키마/권한은 **적용 전 기준선**이며 최신 권한은 이 문서 마지막 운영 반영 절과 [Phase 1-1 결과](PHASE1_1_ACCESS_PRIVACY.md)를 따른다. 기존 데이터·테이블·컬럼·Storage·cron은 변경하지 않았다.

## 1. 조사 원칙

- 운영 Supabase에서는 schema, constraint, index, policy, grant, function/view 정의, bucket 설정만 읽었다.
- 실제 신청·후기·참가자 행과 Storage 객체는 조회하지 않았다. 따라서 값의 중복률, null 비율, 잘못된 날짜 비율은 **미검증**이다.
- 신규 테이블 생성, 컬럼 삭제, 데이터 변경은 수행하지 않았다.
- 아래 “목표 모델”은 설계 제안이며 즉시 적용 SQL이 아니다.

## 2. 현재 스키마 요약

### `application_submissions`

- 책임: 공개 신청 원본, 운영 상태, 매칭 상태, 첨부 metadata를 한 행에 보관
- PK: `id uuid`
- FK: `date_id → dates.id ON DELETE SET NULL`, `matched_with → application_submissions.id`
- 주요 제약: `selection_status IN (pending, selected, rejected)`; 대부분의 입력/상태 컬럼은 nullable
- 중복 축:
  - `applicant_name` / `name`, `applicant_phone` / `phone`
  - `preferred_date text` / `date_id uuid`
  - `payload jsonb` / 개별 입력 컬럼
  - `payload.uploaded_files` / 세 종류 파일 JSONB 컬럼
- 상태: payment/matching 값에 운영 CHECK 제약이 확인되지 않았다. `matched_with`에는 unique·상호성 제약이 없다.
- 인덱스: created_at, date_id, gender+preferred_date, match_group, matching_status, name, payment_status, phone, preferred_date, program_type, selection_status+rejected_at

### `review_submissions`

- 책임: 후기, 애프터 선택, 연락 동의, 당시 참가자 snapshot 저장
- PK: `id uuid`
- FK: `date_id → dates`, reviewer participant/application, first/second/third choice participant는 모두 `ON DELETE SET NULL`
- 중복 축: `first_choice/second_choice/third_choice` text와 각 participant id/name/nickname/kakao_id, 전체 `payload jsonb`
- 제약: 세 consent boolean은 NOT NULL default false; 선택 순위 중복/자기 선택/같은 행사/상대 성별/유일 후기 제약은 없음
- 인덱스: created_at, event_date text, first_choice text, participant_number text. 여덟 개 FK 중 이 테이블의 여섯 FK에 별도 index가 없다.

### `event_participants`

- 책임: 행사에 실제 배정된 신청자와 참가번호/출석 상태 연결
- PK: `id uuid`
- FK: `date_id → dates ON DELETE CASCADE`, `submission_id → application_submissions ON DELETE CASCADE`
- 제약: attendance status CHECK, `(date_id, submission_id)` unique, 비어 있지 않은 참가번호에 `(date_id, participant_number)` partial unique
- 누락: submission_id 단독 FK index는 없다. 한 신청자가 서로 다른 행사에 배정되는 것은 허용된다.

### `dates`

- 책임: 행사 일정, 프로그램, 장소, 성별 정원, 노출 순서
- PK: `id uuid`
- 제약/인덱스: `(program_type, event_date)` unique, `(is_active, display_order, created_at)` index
- 문제: `event_date`가 `text`여서 날짜 유효성, 범위, 정렬 의미를 DB가 보장하지 못한다. max 값의 양수 CHECK도 없다.

### `admin_users`

- 책임: 관리자 allowlist
- PK: `email text`
- 컬럼: name, is_active, created_at
- 문제: `auth.users.id` FK가 없어 이메일 변경/계정 삭제와 참조 무결성이 없다.

### `site_settings`

- 책임: 공개 기능 flag
- PK: `key text`; `enabled boolean NOT NULL`; updated_at
- 현재 `application_open`이 신청 UI, table INSERT, Storage INSERT의 단일 설정이다.

### Views

- `event_participant_public`: selected 참가자와 신청을 join해 id/date/submission/번호/닉네임/**name/kakao_id**/gender 반환
- `review_event_dates`: 활성 dates의 id/date/title/program/order 반환
- 둘 다 owner가 postgres이고 `security_invoker` option이 없다. 자세한 위험은 보안 보고서 참조.

## 2.1 운영 스키마 전체 컬럼 명세

아래는 2026-11-30 운영 metadata 기준이다. `NN`은 NOT NULL이다. 실제 행 값은 조회하지 않았다.

### `application_submissions`

| 컬럼 | 타입 | Null/기본값 | 책임 |
|---|---|---|---|
| `id` | uuid | NN, `gen_random_uuid()` | 신청 PK |
| `applicant_name`, `applicant_phone` | text | nullable | 초기/호환 이름·전화 |
| `name`, `phone` | text | nullable | 현재 UI가 쓰는 이름·전화 |
| `kakao_id`, `gender`, `region`, `school`, `program_type` | text | nullable | 기본 신청 정보 |
| `birth_year` | integer | nullable | 출생 연도 |
| `preferred_date` | text | nullable | 과거/표시용 희망 일정 |
| `date_id` | uuid | nullable | `dates.id` FK |
| `companion_name`, `major`, `residence`, `job`, `smoking` | text | nullable | 프로필 정보 |
| `height`, `weight` | integer | nullable | 프로필 수치 |
| `preferred_age`, `avoided_age`, `avoided_person`, `ideal_type`, `self_intro` | text | nullable | 매칭 선호와 소개 |
| `drink`, `drink_temperature` | text | nullable | 로테이션 음료 |
| `privacy_confirmed`, `student_status_confirmed`, `after_meeting_confirmed`, `refund_confirmed`, `kakao_required_confirmed` | boolean | nullable | 신청 확인/동의 snapshot |
| `payload` | jsonb | NN, default 없음 | 전체 제출 snapshot |
| `employment_files`, `profile_photos`, `ai_character_photos` | jsonb | NN, `[]` | Storage object metadata 배열 |
| `payment_status` | text | NN, `unpaid` | 수동 결제 상태 |
| `selection_status` | text | NN, `pending` | 선정 상태 |
| `matching_status`, `match_group` | text | nullable | 1:1 매칭 상태/그룹 |
| `matched_with` | uuid | nullable | 같은 table self FK |
| `score` | integer | nullable | 관리자 평가 값 |
| `admin_note` | text | nullable | 관리자 내부 메모 |
| `reviewed_at`, `selected_at`, `rejected_at` | timestamptz | nullable | 운영 상태 시각 |
| `created_at` | timestamptz | NN, `now()` | 신청 생성 시각 |

로컬 migration이 추가하는 `religion`은 운영 컬럼과 현재 form/service에서 확인되지 않는다. 운영과 로컬 SQL drift 항목이다.

### `review_submissions`

| 컬럼 | 타입 | Null/기본값 | 책임 |
|---|---|---|---|
| `id` | uuid | NN, `gen_random_uuid()` | 후기 PK |
| `event_date` | text | nullable | 행사 날짜 snapshot |
| `date_id` | uuid | nullable | `dates.id` FK |
| `reviewer_name`, `reviewer_nickname`, `invite_kakao_id` | text | nullable | 작성자 snapshot/연락 ID |
| `reviewer_participant_id` | uuid | nullable | 작성 participant FK |
| `reviewer_submission_id` | uuid | nullable | 작성 application FK |
| `participant_gender`, `participant_number` | text | nullable | 작성자 행사 식별 snapshot |
| `overall_satisfaction`, `traffic_source`, `has_after_interest` | text | nullable | 후기 응답 |
| `first_choice`, `second_choice`, `third_choice` | text | nullable | 선택 번호 snapshot |
| `first_choice_participant_id`, `second_choice_participant_id`, `third_choice_participant_id` | uuid | nullable | 선택 participant FK |
| `first_choice_name`, `second_choice_name`, `third_choice_name` | text | nullable | 선택 당시 이름 snapshot |
| `first_choice_nickname`, `second_choice_nickname`, `third_choice_nickname` | text | nullable | 선택 당시 닉네임 snapshot |
| `first_choice_kakao_id`, `second_choice_kakao_id`, `third_choice_kakao_id` | text | nullable | 선택 당시 연락 ID snapshot |
| `choice_reason`, `good_points`, `improvement_points`, `next_participation` | text | nullable | 자유 후기와 재참여 의향 |
| `operation_consent`, `contact_share_consent`, `one_way_private_confirmed` | boolean | NN, `false` | 필수 동의 snapshot |
| `payload` | jsonb | NN, default 없음 | 전체 후기 snapshot |
| `created_at` | timestamptz | NN, `now()` | 제출 시각 |

### `dates`

| 컬럼 | 타입 | Null/기본값 | 책임 |
|---|---|---|---|
| `id` | uuid | NN, `gen_random_uuid()` | 행사 PK |
| `title`, `event_date` | text | NN | 표시 제목, 날짜 text |
| `program_type` | text | NN, `다대다 로테이션 소개팅` | 프로그램 |
| `location` | text | nullable | 장소 |
| `max_male`, `max_female` | integer | nullable | 성별 정원 |
| `is_active` | boolean | NN, `true` | 공개 선택 가능 여부 |
| `display_order` | integer | NN, `0` | 표시 순서 |
| `created_at` | timestamptz | NN, `now()` | 생성 시각 |

### `event_participants`

| 컬럼 | 타입 | Null/기본값 | 책임 |
|---|---|---|---|
| `id` | uuid | NN, `gen_random_uuid()` | 참가자 PK |
| `date_id` | uuid | NN | 행사 FK |
| `submission_id` | uuid | NN | 신청 FK |
| `participant_number`, `nickname` | text | nullable | 행사 표시 식별자 |
| `attendance_status` | text | NN, `pending` | 출석 상태 |
| `checked_in_at` | timestamptz | nullable | 체크인 시각 |
| `created_at`, `updated_at` | timestamptz | NN, `now()` | 생성/수정 시각. updated_at 자동 갱신 trigger는 없음 |

### `admin_users`, `site_settings`

| 테이블 | 컬럼 명세 |
|---|---|
| `admin_users` | `email text` PK; `name text` nullable; `is_active boolean` NN default true; `created_at timestamptz` NN default now() |
| `site_settings` | `key text` PK; `enabled boolean` NN default false; `updated_at timestamptz` NN default now() |

## 3. 현재 ERD

nullable FK는 Mermaid 표현 한계 때문에 관계 설명에 보완했다.

```mermaid
erDiagram
  DATES ||--o{ APPLICATION_SUBMISSIONS : "date_id (nullable)"
  DATES ||--o{ EVENT_PARTICIPANTS : "date_id"
  APPLICATION_SUBMISSIONS ||--o{ EVENT_PARTICIPANTS : "submission_id"
  APPLICATION_SUBMISSIONS o|--o{ APPLICATION_SUBMISSIONS : "matched_with (nullable self FK)"
  DATES o|--o{ REVIEW_SUBMISSIONS : "date_id (nullable)"
  EVENT_PARTICIPANTS o|--o{ REVIEW_SUBMISSIONS : "reviewer_participant_id"
  APPLICATION_SUBMISSIONS o|--o{ REVIEW_SUBMISSIONS : "reviewer_submission_id"
  EVENT_PARTICIPANTS o|--o{ REVIEW_SUBMISSIONS : "choice participant ids"

  DATES {
    uuid id PK
    text title
    text event_date
    text program_type
    text location
    int max_male
    int max_female
    boolean is_active
    int display_order
  }
  APPLICATION_SUBMISSIONS {
    uuid id PK
    uuid date_id FK
    uuid matched_with FK
    text name
    text applicant_name
    text phone
    text applicant_phone
    text preferred_date
    jsonb payload
    jsonb employment_files
    jsonb profile_photos
    jsonb ai_character_photos
    text payment_status
    text matching_status
    text selection_status
  }
  EVENT_PARTICIPANTS {
    uuid id PK
    uuid date_id FK
    uuid submission_id FK
    text participant_number
    text nickname
    text attendance_status
  }
  REVIEW_SUBMISSIONS {
    uuid id PK
    uuid date_id FK
    uuid reviewer_participant_id FK
    uuid reviewer_submission_id FK
    uuid first_choice_participant_id FK
    uuid second_choice_participant_id FK
    uuid third_choice_participant_id FK
    text first_choice
    text second_choice
    text third_choice
    jsonb payload
  }
  ADMIN_USERS {
    text email PK
    text name
    boolean is_active
  }
  SITE_SETTINGS {
    text key PK
    boolean enabled
    timestamptz updated_at
  }
```

## 4. 핵심 설계 질문 판정

### 4.1 `applicant_name/name`, `applicant_phone/phone`

- **확인**: 현재 신청 코드는 두 쌍에 같은 값을 동시에 INSERT한다.
- **미확인**: 기존 모든 행에서 값이 같은지는 행을 읽지 않았으므로 알 수 없다.
- 권장: `name/phone`을 canonical로 정하고 legacy 컬럼은 호환 View/동기화 trigger를 거쳐 단계적으로 deprecated 표시한다. 삭제는 마지막 단계에서도 별도 승인 전 하지 않는다.
- 사전 검증은 값 자체를 출력하지 않고 `count(*) FILTER (WHERE ... IS DISTINCT FROM ...)` 형태의 집계만 사용한다.

### 4.2 `preferred_date`와 `date_id`

- `preferred_date`는 초기 text snapshot, `date_id`는 후속 정규화 FK다. 현재 서비스는 둘 다 기록한다.
- 목표: `date_id`를 관계 기준으로 하고 사용자에게 보였던 날짜/문구가 법적·운영 snapshot으로 필요하면 명시적 `preferred_date_snapshot` 개념으로 분리한다.
- dates가 삭제되면 FK는 SET NULL이므로 text만 남는다. 행사 삭제보다 archive(`is_active=false`)가 안전하다.

### 4.3 `payload`와 개별 컬럼

- 현재 payload는 “원본/호환 백업”, 개별 컬럼은 검색·관리용이지만 어느 쪽이 진실의 원천인지 DB가 보장하지 않는다.
- 권장: 공개 입력 RPC가 한 번 검증한 값으로 둘을 생성하고 schema_version을 payload에 둔다. 개별 컬럼을 canonical로 삼고 payload는 제출 당시 immutable snapshot으로 명시한다.
- JSONB 검색이 실제 필요할 때만 GIN 또는 expression index를 추가한다. 현재 사용 쿼리에는 JSONB 검색이 확인되지 않아 무조건 index하지 않는다.

### 4.4 날짜 text 타입

- `dates.event_date`, 신청/후기의 날짜는 text다.
- 목표: `dates.event_date date NOT NULL`; 표시 문구는 title 또는 timezone-aware 시작 시각 컬럼으로 분리한다.
- 안전한 순서: nullable date shadow column 추가 → 파싱 가능성 집계 → backfill → dual-write → FK 기반 read 전환 → NOT NULL/unique 검증. 기존 text 컬럼 삭제는 하지 않는다.

### 4.5 후기 1/2/3순위

- 고정 3개 컬럼은 폼에는 단순하지만 검증·통계·순위 확장·중복 방지가 어렵다.
- 목표 `review_choices(review_id, rank, participant_id)`로 정규화하고 `(review_id, rank)`, `(review_id, participant_id)` unique를 둔다.
- 기존 컬럼은 backfill/dual-write 기간 동안 유지하고 관리자 통계 결과를 비교한다.

### 4.6 매칭 정보

- `matched_with` self FK와 `match_group`은 1:1 방향성·상호성·행사·생성자·상태 변경 이력을 보장하지 않는다.
- 목표 `matches`와 `match_members` 또는 두 participant FK를 가진 명시적 match table이다. 후기 상호 선택 결과와 운영자 확정을 분리하고 상태/확정 시각/audit actor를 기록한다.

### 4.7 신청자·참가자·일정 참조 무결성

- event participant가 가진 `date_id`와 연결 application의 `date_id`가 같은지 DB 제약이 없다.
- review date, reviewer participant date, choices date가 같은지도 제약이 없다.
- 단순 FK만으로 다중 테이블 동일성은 보장되지 않으므로 서버 함수에서 잠금/검증하거나 composite key를 설계한다.

### 4.8 관리자 식별

- 이메일 PK를 Auth UUID FK로 확장한다. `user_id` backfill은 `auth.users`와 서버에서만 수행하고 불일치 계정은 수동 검토한다.
- `is_application_admin()`은 `auth.uid()`와 active row를 비교하도록 전환한다. email은 감사 표시용 snapshot으로 유지 가능하다.

### 4.9 개인정보와 Storage lifecycle

- DB에는 file bucket/path metadata가 있고 Storage는 별도 객체다. DB cascade만으로 객체가 삭제되지 않는다.
- 목표: file asset registry에 owner/application, category, object path, retention deadline, deletion status를 두고 service job이 양쪽을 idempotent하게 처리한다.
- 개인정보 원문은 audit log에 남기지 않고 object id/result/error code만 기록한다.

### 4.10 기존 데이터 호환성

- 모든 변경은 expand → backfill → dual-read/write → 검증 → cutover → 장기 deprecate 순서로 한다.
- PK/FK/기존 컬럼/기존 JSONB를 바로 삭제하거나 rewrite하지 않는다.
- migration마다 down 전략보다 먼저 backup/restore와 forward-fix 전략을 준비한다.

## 5. 인덱스와 제약 감사

### 현재 PK, FK, CHECK, UNIQUE

| 테이블 | 확인된 제약/고유성 |
|---|---|
| `application_submissions` | PK id; date_id → dates ON DELETE SET NULL; matched_with self FK; selection_status CHECK |
| `review_submissions` | PK id; date/reviewer/세 choice FK는 ON DELETE SET NULL; choice 중복 UNIQUE 없음 |
| `event_participants` | PK id; date/application FK는 ON DELETE CASCADE; attendance CHECK; `(date_id,submission_id)` unique index; 비어 있지 않은 `(date_id,participant_number)` partial unique index |
| `dates` | PK id; `(program_type,event_date)` unique index |
| `admin_users` | PK email |
| `site_settings` | PK key |

운영 metadata에는 로컬 SQL의 `application_submissions_matching_status_program_check`가 없고 payment status CHECK도 없다.

### 현재 인덱스

- application: PK, created_at, date_id, gender+preferred_date, match_group, matching_status, name, payment_status, phone, preferred_date, program_type, selection_status+rejected_at
- dates: PK, active+display_order+created_at, unique program_type+event_date
- participants: PK, date+created_at, unique date+submission, partial unique date+number
- reviews: PK, created_at, event_date, first_choice, participant_number
- admin/settings: PK index

### 확인된 누락 FK 인덱스

Supabase advisor가 다음 8개를 보고했다.

- `application_submissions.matched_with`
- `event_participants.submission_id`
- `review_submissions.date_id`
- `review_submissions.reviewer_participant_id`
- `review_submissions.reviewer_submission_id`
- `review_submissions.first_choice_participant_id`
- `review_submissions.second_choice_participant_id`
- `review_submissions.third_choice_participant_id`

FK index는 parent DELETE/UPDATE와 join 성능에 중요하다. 단, 현재 데이터량과 실제 query plan을 확인한 뒤 `CREATE INDEX CONCURRENTLY` 또는 Supabase가 허용하는 안전한 방식으로 추가한다. 참고: [Supabase `unindexed_foreign_keys` lint](https://supabase.com/docs/guides/database/database-linter?lint=0001_unindexed_foreign_keys)

### “unused index” 경고

advisor는 application/date/matching/review 관련 8개 index 사용 없음도 보고했다. 운영 기간·통계 reset·현재 기능 중단 때문에 사용량 0일 수 있으므로 **즉시 삭제하지 않는다**. `pg_stat_user_indexes`, query pattern, 쓰기 비용을 충분한 기간 관찰한 뒤 결정한다. 참고: [Supabase `unused_index` lint](https://supabase.com/docs/guides/database/database-linter?lint=0005_unused_index)

### 추가 권장 제약

- dates max 값 양수/합리 범위 CHECK
- birth_year, height, weight, score의 허용 범위 CHECK
- payment/matching status CHECK 또는 lookup enum table
- 후기 순위 unique와 self-choice 금지
- event/date/application 일치의 서버 검증
- 관리자 UUID unique/FK

기존 값이 제약을 위반할 수 있으므로 먼저 `NOT VALID` CHECK/FK를 추가하고 정리 후 `VALIDATE CONSTRAINT`하는 전략을 사용한다.

## 6. 운영 접근·데이터 흐름 명세

### 데이터 생성과 수정 흐름

| 흐름 | 생성/수정 객체 | 현재 주체와 방식 |
|---|---|---|
| 신청 | Storage objects → application row | anon 브라우저가 파일을 먼저 올리고 application을 INSERT. 현재 open=false로 차단 |
| 선정 | application UPDATE → participant UPSERT | active admin. 두 요청은 하나의 transaction이 아님 |
| 결제/1:1 매칭 | application UPDATE | active admin browser |
| 후기 | participant/date View SELECT → review INSERT | anon/authenticated 공개 browser |
| AI 캐릭터 | Storage INSERT → application JSONB UPDATE | active admin browser와 로컬 ComfyUI |
| 탈락 삭제 | application DELETE | pg_cron이 SECURITY DEFINER 함수를 호출하도록 로컬 SQL이 설계됨 |

### 운영 RLS 정책

| 객체/명령 | 역할 | 정책 조건 | 판정 |
|---|---|---|---|
| `admin_users SELECT` | authenticated | `is_application_admin()` | 관리자만 |
| `application_submissions SELECT/UPDATE` | authenticated | 관리자 확인; UPDATE는 USING/WITH CHECK 모두 있음 | 관리자만 |
| application INSERT | anon | permissive open + restrictive open | 닫힘 상태 거부 |
| application INSERT | authenticated | permissive true + restrictive open | 일반 로그인도 닫힘 상태 거부; 재개 시 컬럼 제한 없음 |
| `dates SELECT` | anon | active=true | 공개 활성 일정 |
| `dates ALL` | authenticated | 관리자 확인 | 관리자 관리 |
| `event_participants ALL` | authenticated | 관리자 확인 | 관리자 관리 |
| `review_submissions INSERT` | anon/authenticated | `WITH CHECK (true)` | 검증 없는 공개 입력, 개선 필요 |
| `review_submissions SELECT` | authenticated | 관리자 확인 | 관리자만 |
| `site_settings SELECT` | anon/authenticated | key=`application_open` | 공개 flag만 |

RLS와 별도로 운영 table grants는 여러 객체에서 anon/authenticated에 DELETE/INSERT/REFERENCES/SELECT/TRIGGER/TRUNCATE/UPDATE가 넓게 부여되어 있다. RLS가 행 DML을 일부 제한하지만 최소 권한이 아니며 [SECURITY_AUDIT.md](SECURITY_AUDIT.md)의 Phase 1 대상이다.

### Storage 정책

- bucket: `application-files`, private, 10 MiB, allowed MIME 제한 없음
- anon INSERT: bucket과 `application_open=true`를 요구하는 permissive+restrictive 조합
- authenticated 일반 INSERT: bucket permissive 정책이 있으나 restrictive 정책이 admin 또는 open을 추가 요구
- authenticated admin: SELECT/INSERT/UPDATE 허용, bucket과 관리자 확인 조건
- DELETE 정책은 확인되지 않았다. DB application 삭제와 object 삭제는 자동 연동되지 않는다.

### Views

| View | 정의/사용 | 운영 권한과 문제 |
|---|---|---|
| `review_event_dates` | active dates의 id/date/title/program/order | anon/auth SELECT. postgres owner, security_invoker 미설정 |
| `event_participant_public` | selected application과 participant join, 이름·카카오 ID 포함 | anon/auth SELECT. 개인정보 노출 및 base RLS 우회 |

### RPC와 함수

| 함수 | 특성 | 실행 권한/문제 |
|---|---|---|
| `is_application_admin()` | STABLE SECURITY DEFINER, search_path public, email+active 검사 | authenticated/service_role만 확인. 이메일 식별 개선 예정 |
| `delete_expired_rejected_submissions()` | SECURITY DEFINER, rejected 30일 초과 DELETE | PUBLIC/anon/authenticated 실행 가능. 즉시 권한 축소 대상 |
| `rls_auto_enable()` | SECURITY DEFINER event-trigger function, public table 생성 시 RLS enable | PUBLIC/anon/authenticated 실행권한 불필요 |

### Trigger와 Cron

- public table row trigger는 운영 metadata에서 확인되지 않았다. 특히 `event_participants.updated_at` 자동 갱신 trigger가 없다.
- event trigger `ensure_rls`가 CREATE TABLE/CREATE TABLE AS/SELECT INTO 후 `rls_auto_enable()`을 실행한다.
- Storage schema에는 Supabase 관리용 bucket/object 보호·updated_at trigger가 있다. 애플리케이션 migration에서 임의 변경하지 않는다.
- 로컬 SQL은 매일 03:20에 탈락 신청 삭제 함수 schedule을 시도한다. 실제 cron job 존재·owner·최근 성공 여부는 이번 metadata 범위에서 확인하지 않았다.

### Supabase Auth

- 관리자만 Auth email/password를 사용한다. 일반 신청자/참가자는 Auth user가 아니다.
- `admin_users`는 email PK이고 `auth.users` FK가 없다.
- 브라우저는 publishable key를 사용하며 service-role/secret key는 저장소에서 확인되지 않았다.
- 목표는 Auth UUID FK, MFA와 onboarding/offboarding runbook이다.

### 개인정보 보존과 삭제

- form 고지: 행사 진행 후 3개월 이내 폐기
- 구현: selection_status=rejected이고 rejected_at 30일 초과 application DELETE
- 미구현/미확인: pending/selected/review/participant/Storage의 행사 기준 삭제, legal hold, 실패 재처리, 파기 증적
- DB cascade는 participant를 삭제할 수 있지만 Storage object를 삭제하지 않는다. 정책 확정 전 자동 삭제 범위를 확대하지 않는다.

### 마이그레이션 관리

- 로컬 timestamp SQL은 16개이나 운영 migration history는 빈 목록이다.
- 로컬 migration에는 destructive drop과 data update가 있어 운영에 일괄 재실행하지 않는다.
- [Supabase CLI v3 changelog](https://supabase.com/changelog/supabase-cli-v3)에 따라 v3는 local-first/hosted confirmation 동작이므로 명령 사용 전 `supabase --help`와 version을 확인한다.
- 향후 순서: 운영 schema-only baseline → drift ledger → 격리 branch 재현 → forward migration → advisor/role test → production 승인.

## 7. 목표 ERD 제안

아래는 장기 목표다. 기존 테이블을 한 번에 교체하지 않는다.

```mermaid
erDiagram
  AUTH_USERS ||--o| ADMIN_USERS : "user_id"
  EVENT_DATES ||--o{ APPLICATIONS : "requested_event_id"
  APPLICATIONS ||--o{ EVENT_PARTICIPANTS : "submission_id"
  EVENT_DATES ||--o{ EVENT_PARTICIPANTS : "event_id"
  EVENT_PARTICIPANTS ||--o{ REVIEWS : "reviewer_participant_id"
  REVIEWS ||--o{ REVIEW_CHOICES : "review_id"
  EVENT_PARTICIPANTS ||--o{ REVIEW_CHOICES : "chosen_participant_id"
  EVENT_DATES ||--o{ MATCHES : "event_id"
  MATCHES ||--|{ MATCH_MEMBERS : "match_id"
  EVENT_PARTICIPANTS ||--o{ MATCH_MEMBERS : "participant_id"
  APPLICATIONS ||--o{ FILE_ASSETS : "application_id"

  AUTH_USERS {
    uuid id PK
  }
  ADMIN_USERS {
    uuid user_id PK_FK
    text email_snapshot
    text name
    boolean is_active
  }
  EVENT_DATES {
    uuid id PK
    date event_date
    text title
    text program_type
    boolean is_active
  }
  APPLICATIONS {
    uuid id PK
    uuid requested_event_id FK
    jsonb submitted_snapshot
    int schema_version
    text selection_status
    timestamptz retention_due_at
  }
  EVENT_PARTICIPANTS {
    uuid id PK
    uuid event_id FK
    uuid submission_id FK
    text participant_number
    text attendance_status
  }
  REVIEWS {
    uuid id PK
    uuid reviewer_participant_id FK
    text satisfaction
    boolean contact_share_consent
  }
  REVIEW_CHOICES {
    uuid review_id PK_FK
    smallint rank PK
    uuid chosen_participant_id FK
  }
  MATCHES {
    uuid id PK
    uuid event_id FK
    text source
    text status
    timestamptz confirmed_at
  }
  MATCH_MEMBERS {
    uuid match_id PK_FK
    uuid participant_id PK_FK
  }
  FILE_ASSETS {
    uuid id PK
    uuid application_id FK
    text bucket
    text object_path
    text category
    timestamptz retention_due_at
    timestamptz deleted_at
  }
```

## 8. 운영 스키마와 로컬 SQL 불일치

- 로컬에는 timestamp형 SQL 16개가 있으나 Supabase migration history 조회 결과는 빈 목록이었다.
- 운영에는 로컬 SQL로 설명되는 객체 외에도 `rls_auto_enable()`와 event trigger, 광범위 grant, authenticated application/file INSERT 정책이 있다.
- 반대로 로컬 SQL의 `religion` 컬럼과 `application_submissions_matching_status_program_check`는 운영 metadata에서 확인되지 않았다.
- 일부 로컬 migration은 과거 View/컬럼을 drop하거나 data update를 포함하므로 “처음부터 전부 재실행”하면 안 된다.
- 먼저 운영 schema-only dump와 로컬 예상 schema를 diff하고, 객체별로 `already present / drift / obsolete / manual` 상태를 기록한다.
- 기준선 migration은 운영 객체를 덮어쓰지 않는 형태로 만들고 migration history repair는 preview/branch에서 재현한 뒤 적용한다.

## 9. 데이터 검증 계획(값 미노출)

Phase 4에서 다음은 결과를 count만 반환하도록 수행한다.

- legacy/canonical 이름·전화 불일치 count
- preferred_date와 dates FK 날짜 불일치 count
- JSONB와 개별 컬럼 불일치 count 및 schema key 분포
- 파싱 불가능 event_date count
- 같은 review 내 중복 choice/self choice/cross-date choice count
- 비대칭 matched_with, 같은 성별/다른 event match count
- DB metadata에는 있으나 Storage에 없는 객체 및 반대 방향 orphan count
- retention_due 초과 DB/Storage count

개인정보 원문, object path 전체, 연락처, 이름은 감사 출력과 CI artifact에 남기지 않는다.

## 10. Phase 1-1 적용 예정 계약

- 마이그레이션: [`20261130115736_phase1_1_access_privacy.sql`](../supabase/migrations/20261130115736_phase1_1_access_privacy.sql). Supabase CLI 3.4.0 `migration new`로 생성했으며 기존 16개 migration은 수정하지 않았다.
- `event_participant_public`의 기존 컬럼은 유지하되 `security_invoker=true`, anon 접근 철회, authenticated SELECT+기존 관리자 RLS로 제한한다. 일반 authenticated 사용자는 행을 볼 수 없다. 원본 신청/참가자 RLS는 완화하지 않는다.
- 공개 후기는 `get_review_participants(p_date_id uuid)` RPC로 활성 행사·selected·신청/참가자 행사 일치·안전한 번호 형식을 만족하는 참가자의 `id/participant_number/gender`만 조회한다. 참가번호는 현재 폼 예시인 `남자 N번`/`여자 N번`(N=1~999) 전체 일치만 공개하며 임의 이름·전화·ID/추가 문구를 반환하지 않는다. 원본 값은 수정하지 않는다. 개인정보 snapshot, nickname, submission UUID는 반환하지 않는다. 참가자 UUID는 기존 후기 FK 호환에 필요하다. 실제 운영 번호 형식과 행사 관계는 행 미조회로 미검증이며 다른 형식/불일치는 공개 목록에서 제외된다.
- RPC는 공개 projection만 허용하는 의도적인 SECURITY DEFINER 예외다. 고정 `pg_catalog` search_path, 정적 SELECT, 완전 수식된 base table, 명시적 anon/authenticated EXECUTE를 사용한다. 참가자 신원 인증은 제공하지 않는다.
- `review_event_dates`는 invoker View로 바꾸고 active dates SELECT 정책에 authenticated를 추가한다. 비활성 행은 관리자만 조회한다.
- `delete_expired_rejected_submissions`는 invoker로 전환하고 PUBLIC/anon/authenticated 실행권한을 철회한다. 운영 `cron.job`의 활성 job 1은 `postgres`, `20 3 * * *`, 기존 cleanup 호출임을 재확인했다. schedule과 본문은 변경하지 않는다. service_role/owner 경로만 유지한다.
- `is_application_admin`은 OID/boolean RPC 계약과 이메일 allowlist를 유지한다. `auth.uid() IS NOT NULL`, active/email 확인, `search_path=pg_catalog`로 보강한다. admin_users SELECT 정책의 재귀를 피하려고 definer는 유지한다. UUID 식별 전환은 이번 범위가 아니다.
- `rls_auto_enable`의 웹/service_role EXECUTE는 철회한다. postgres owner, `ensure_rls`, 함수 본문과 자동 RLS 동작은 보존한다.
- 6개 테이블과 두 View에서 PUBLIC/anon/authenticated의 table 및 column ACL을 함께 초기화한 뒤 필요한 권한만 부여한다. DELETE/TRUNCATE/TRIGGER/REFERENCES/MAINTAIN은 웹 역할에서 제거한다. 관리자 신청 UPDATE는 기존 운영 컬럼과 AI 파일 metadata로 한정한다.
- 공개 신청 INSERT는 입력 컬럼 allowlist만 허용한다. payment/selection/matching/admin_note 등 운영값과 id/created_at은 지정할 수 없다. 기존 default를 사용하며 1:1 matching NULL은 기존 관리자 UI에서 unmatched로 해석한다. 기존 행은 바뀌지 않는다.
- 신규 후기의 reviewer_name/invite_kakao_id는 본인 입력값이고 participant/choice FK·번호는 유지한다. 공개 클라이언트는 reviewer_submission_id와 타인 이름/닉네임/연락처 snapshot을 생성하지 않는다. 기존 snapshot은 보존하고 관리자만 읽는다.
- `payload`와 후기 participant FK는 여전히 신뢰할 수 없는 공개 입력이다. 신원·동일 행사·중복·동의 검증은 Phase 1-2에 남는다. 파일 metadata 검증과 신청 재개도 완료 처리하지 않는다.
- `application_open=false`, application/Storage의 4개 RESTRICTIVE 정책과 기존 Storage 파일은 보존한다. 운영 setting 값 자체는 이번 원격 메타데이터 조회 범위에서 읽지 않았으며, 적용 SQL의 사전 조건과 격리 테스트로 false를 확인한다.

운영 history는 재조회에서도 빈 목록이었다. public schema의 postgres/supabase_admin 기본 ACL이 향후 테이블/함수에 넓은 권한을 재부여하는 점도 확인했다. 이번에는 기존 대상 객체를 명시적으로 축소하며 플랫폼 전체 default ACL은 변경하지 않는다. 새 객체는 매번 RLS/GRANT/EXECUTE를 검토해야 한다.

운영 적용 전 최종 검증에서 migration의 guard를 보강했다. 전체 대상 RLS 정책 manifest(조건/role/명령/permissive), storage.objects RLS, owner/overload/role elevation, View 정의, cron, service_role 전제를 검사하며 false 설정 행을 FOR SHARE로 잠근다. 적용 후에는 모든 대상 컬럼의 SELECT/INSERT/UPDATE 상한과 PUBLIC/상속 EXECUTE까지 확인한다. 과거 16개 SQL은 수정하지 않았다. 기존 PostgreSQL/PostgREST 검증에 더해 사용자 승인 DEV에서 실제 Auth/Storage/Chrome 통합을 통과했다. 최신 실행 결과와 운영 적용 후 확인 범위는 Phase 보고서의 최신 DEV 절을 기준으로 한다.

## 11. 독립 DEV baseline(2026-11-30 당시 DEV 적용 완료·운영 적용 전)

- PROD `zvyjsibehrbpcmeztkln`: PostgreSQL 17.6, 현재 6개 테이블/110개 실제 테이블 컬럼, View 2개, 함수 3개, 제약 18개, 인덱스 26개, 관련 정책 20개. migration history는 빈 목록이다. 이번에도 실제 행·사진·파일은 읽지 않았다.
- DEV `byxpuzwamddaemzdquwu`: 초기 public 빈 상태를 확인한 뒤 사용자 승인으로 baseline과 최종 Phase 1-1을 적용했다. 6개 table/110개 컬럼/18개 제약/26개 index/20개 RLS 정책을 확인했다. PostgreSQL 17.12의 기본 `rls_auto_enable`/`ensure_rls`는 유지했고 운영의 오래된 본문으로 덮어쓰지 않았다. 실제 pg_cron과 private bucket도 구성했다.
- [`dev-baseline.sql`](../supabase/development/dev-baseline.sql)은 운영 catalog의 table/column/default/PK/FK/CHECK/index/View/function/policy로 생성했다. nullable·중복·TEXT 날짜 등 기존 contract를 유지하며 운영 데이터나 과거 data UPDATE/DROP SQL을 포함하지 않는다. 물리적 dropped-column ordinal gap은 재현하지 않는다.
- Auth/Storage 시스템 table/function/role은 생성·치환하지 않는다. 애플리케이션의 storage.objects 정책 7개와 private application-files 설정(10 MiB, MIME 제한 없음)만 추가한다. Storage 객체는 복사하지 않는다.
- 의도적 안전 차이: 민감 participant View는 처음부터 invoker+웹 접근 철회, cleanup은 invoker+owner/service_role만 EXECUTE, 웹 ALL/DELETE/TRUNCATE/TRIGGER/REFERENCES/MAINTAIN은 복제하지 않는다. bootstrap 시 공개 application/review INSERT도 철회 상태이며 Phase 1-1이 allowlist를 부여한다. table/column의 업무상 최소 grant는 제공하되 취약한 원본 ACL 자체를 재현하는 실험은 하지 않는다. RLS 조건/역할/명령 20개는 운영과 같다.
- baseline은 DEV private identity sentinel과 application_open=false 설정만 seed한다. 실제 DEV pg_cron extension/job을 생성하며 production과 같은 postgres owner/`20 3 * * *`/cleanup command로 guard를 충족한다. scheduler는 DEV 데이터만 대상으로 하고 만료 rejected fixture는 만들지 않는다. 수동 cleanup 실행은 테스트에 포함하지 않는다.
- 운영 집계는 사용자가 실행하여 카운트 8개가 모두 0이었다고 보고했다. 별도 전처리는 하지 않는다. 현재 활성 selected 대상이 없다는 한계가 있어 미래 번호·행사 관계 호환성은 계속 검증한다.
- sentinel/기존 preflight 통과 → 기존 최종 migration 한 파일 → postflight를 실제 DEV에서 통과했다. guard 제거·RLS 완화는 없었다. DEV history는 `20261130144608 youth_campus_dev_baseline`, `20261130144729 phase1_1_access_privacy`이며 운영 history는 변경하지 않았다. 실제 Auth/Storage 및 브라우저 결과·잔여 제한은 Phase 보고서의 최신 DEV 검증 절을 따른다.

## 12. Production Phase 1-1 반영(2026-12-01)

사용자 최종 승인 후 검증된 단일 migration을 COMMIT하고 preflight/postflight를 통과했다. 업무 테이블6개·컬럼110개·제약18개·index26개와 기존 행/파일을 보존했다. 두 View는 invoker이며 민감 participant View의 익명 접근을 철회했다. 공개 `get_review_participants(uuid)`는 id/participant_number/gender만 반환하고 활성·선정·같은 행사·안전한 번호 조건을 검증한다.

cleanup은 invoker로 전환하고 PUBLIC/anon/authenticated EXECUTE를 철회했다. rls_auto_enable의 웹/service_role EXECUTE도 철회했다. table/column 권한·관리자 RLS·PUBLIC 상속은 운영 postflight로 확인했다. application_open=false·신청 차단4정책·cron을 유지했고 migration history는 생성/수정하지 않았다. Advisor ERROR0/WARN4다. 후기 인증·서버 payload 검증·회원/정규화/Storage lifecycle은 미구현이다. 프런트 배포와 실제 확인 결과는 [Phase 보고서](PHASE1_1_ACCESS_PRIVACY.md)를 따른다.
