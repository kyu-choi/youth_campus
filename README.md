# 청춘캠퍼스

대학생 소개팅 프로그램의 공개 안내, 신청, 참가자 운영, 후기와 매칭 관리를 지원하는 정적 웹 프로젝트입니다.

현재 홈페이지와 관리자·후기 기능은 유지되고 있으며, 신규 소개팅 신청은 `site_settings.application_open=false`와 RLS/Storage 정책으로 임시 중단되어 있습니다.

## 기술 스택

- HTML / CSS / Vanilla JavaScript
- Supabase PostgreSQL / Auth / Storage
- Cloudflare Pages
- Supabase JS v2 CDN

빌드 도구나 package dependency 없이 HTML의 `defer` script 순서로 실행됩니다.

## 주요 페이지

- `public/index.html`: 랜딩, 소개팅 안내, 신청 상태, 정보/문의
- `public/review.html`: 행사 후기 및 애프터 선택
- `public/admin.html`: 신청·결제·선정·참가자·1:1 매칭 관리
- `public/review-admin.html`: 후기, 득표, 선택 흐름, 상호 선택 관리

## 로컬 실행

파일 직접 열기보다 repository root에서 로컬 HTTP server를 사용합니다.

```powershell
python -m http.server 8080 --directory public
```

브라우저에서 `http://localhost:8080/`을 열고 네 페이지와 개발자 도구 console을 확인합니다. 운영 Supabase에 연결된 설정이므로 실제 제출·관리자 변경은 테스트하지 않습니다.

## Repository 구조

```text
.
├── AGENTS.md
├── public/
│   ├── *.html
│   ├── instagram.svg
│   └── src/
│       ├── assets/
│       ├── styles/
│       └── js/
├── docs/
└── supabase/migrations/
```

`public/`만 웹 배포 대상이며 설계 문서, SQL, 내부 자료는 외부에 유지합니다.

## 개발 시작

1. [AGENTS.md](AGENTS.md)를 읽습니다.
2. 작업 범위에 맞는 설계 문서를 확인합니다.
3. 기존 코드와 운영 metadata 차이를 확인한 뒤 작은 변경으로 작업합니다.
4. `git diff --check`, 참조 경로, 네 페이지 smoke test를 수행합니다.

## 설계 문서

- [통합 기획지침](docs/PROJECT_GUIDELINES.md)
- [시스템 아키텍처](docs/SYSTEM_ARCHITECTURE.md)
- [데이터베이스 설계](docs/DATABASE_DESIGN.md)
- [보안 감사](docs/SECURITY_AUDIT.md)
- [프로젝트 감사](docs/PROJECT_AUDIT.md)
- [리팩토링 계획](docs/REFACTORING_PLAN.md)

## Supabase 주의사항

- 브라우저에는 publishable key만 둡니다.
- 운영 DB와 로컬 migration history가 일치하지 않으므로 기존 SQL을 일괄 재실행하지 않습니다.
- 운영 변경 전 schema baseline, RLS/GRANT, 역할별 contract를 격리 환경에서 검증합니다.
- 실제 개인정보 행과 Storage 파일을 개발·문서화 목적으로 조회하지 않습니다.

## 배포

Cloudflare Pages Dashboard에서 Build output directory를 `public`, Production branch를 `main`으로 설정합니다. 저장소에는 원격 설정 파일이 없으므로 Preview 검증 후 사용자가 직접 변경합니다.

배포 전 최소 확인 항목:

- 랜딩과 정보 페이지 정상 표시
- 신청 버튼과 직접 `#application-form` 접근이 닫힘 상태 유지
- 후기/관리자 페이지 script와 asset 200 응답
- PC/모바일 layout
- `git diff --check`와 의도하지 않은 배포 파일 여부

Git commit/push와 원격 Supabase/Cloudflare 변경은 명시적인 승인 후에만 수행합니다.
