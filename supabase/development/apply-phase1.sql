-- DEV ONLY; execute only after explicit user approval.
-- psql wrapper. For MCP concatenate assert-dev.sql + the migration text
-- and use project_id=byxpuzwamddaemzdquwu, verifying get_project first.
\set ON_ERROR_STOP on
\ir assert-dev.sql
\ir ../verification/phase1-1-preflight.sql
\ir ../migrations/20261130115736_phase1_1_access_privacy.sql
\ir ../verification/phase1-1-postflight.sql
