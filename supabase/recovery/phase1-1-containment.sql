-- Emergency containment AFTER the migration committed, only with separate
-- production authorization. This deliberately does NOT restore unsafe ACLs.
-- Existing application closure and Storage/admin policies remain unchanged.
-- Public review participant options will be unavailable until forward-fixed.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '30s';
alter view public.event_participant_public set (security_invoker = true);
revoke all on public.event_participant_public from public, anon;
revoke all on function public.get_review_participants(uuid)
  from public, anon, authenticated, service_role;
revoke all on function public.delete_expired_rejected_submissions()
  from public, anon, authenticated;
revoke all on function public.rls_auto_enable()
  from public, anon, authenticated, service_role;
notify pgrst, 'reload schema';
commit;
