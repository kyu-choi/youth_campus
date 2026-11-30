-- APPROVAL REQUIRED: do not run before the user approves this aggregate query.
-- Separate from metadata preflight/postflight; never auto-include this file.
-- One aggregate row only: no names, contacts, payloads, photos, UUIDs, dates,
-- participant numbers, grouping, samples or per-event results are returned.
-- Run as postgres in a READ ONLY transaction; a web role could hide rows via RLS.
-- Scope: active events + selected applications currently eligible for review.
-- Category counts overlap; do not add them. Zero rows is not proof that future
-- events or externally assigned numbers will follow the new contract.
with candidate_flags as (
  select
    coalesce(d.is_active and s.selection_status = 'selected', false) as is_candidate,
    coalesce(p.participant_number <> '', false) as has_legacy_number,
    coalesce(p.participant_number ~ '^(남자|여자) [1-9][0-9]{0,2}번$', false) as has_safe_number,
    s.date_id is null as has_null_application_date,
    coalesce(s.date_id = p.date_id, false) as has_matching_event
  from public.event_participants p
  left join public.application_submissions s on s.id = p.submission_id
  left join public.dates d on d.id = p.date_id
)
select
  count(*) filter (where is_candidate) as active_selected_participants,
  count(*) filter (where is_candidate and has_legacy_number) as legacy_visible_candidates,
  count(*) filter (where is_candidate and not has_legacy_number) as number_unassigned,
  count(*) filter (where is_candidate and has_legacy_number and not has_safe_number) as number_format_exclusions,
  count(*) filter (where is_candidate and has_legacy_number and has_null_application_date) as application_date_null_exclusions,
  count(*) filter (where is_candidate and has_legacy_number
    and not has_null_application_date and not has_matching_event) as event_mismatch_exclusions,
  count(*) filter (where is_candidate and has_safe_number and has_matching_event) as new_visible_candidates,
  count(*) filter (where is_candidate and has_legacy_number
    and not (has_safe_number and has_matching_event)) as total_new_exclusions
from candidate_flags;
